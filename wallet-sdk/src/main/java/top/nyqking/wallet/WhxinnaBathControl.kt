/*
 * Uses the network bath calls already in the bundled whxinna-kmp @ 03050abd (MIT).
 * Only the signed-in user's balance is selectable. A mutation response is never a receipt.
 */
package top.nyqking.wallet

import com.whxinna.kmp.model.DeviceInfo
import com.whxinna.kmp.model.WhxinnaApiException
import com.whxinna.kmp.network.WhxinnaApi
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * One controller per authorization. All durable state lives in the account-bound journal.
 * Only start() and end() may contact a device, both from a live, single-use UI decision.
 */
internal class WhxinnaBathControl(
    private val access: WhxinnaWalletAccess,
    val login: WalletLogin.Connected,
    store: WhxinnaSessionPersistence,
    private val now: () -> Long,
) : BathControl {
    private val journal = BathJournal(store, login.owner)
    private val mutex = Mutex()
    private val mutable = MutableStateFlow(BathState())
    override val state = mutable.asStateFlow()
    private var quote: BathQuote? = null
    private var quotedAt = 0L
    private var generation = 0L
    private var shown: WaterMark? = null
    private var receipt: RelatedReceipt? = null

    override fun leave(dismissReceipt: Boolean) {
        generation++
        quote = null
        val state = mutable.value
        mutable.value = state.copy(
            preview = null,
            use = state.use?.takeUnless { dismissReceipt && it.terminal },
            problem = state.problem.takeIf { state.unresolved },
            fault = state.fault.takeIf { state.unresolved },
        )
    }

    private suspend fun <T> read(step: BathStep, block: suspend WhxinnaApi.() -> T): T =
        access.waterCall(login, step, block)

    private fun show(use: BathUse?, mark: WaterMark? = null, problem: BathProblem? = null, fault: BathFault? = null) {
        quote = null
        shown = mark
        receipt = null
        mutable.value = BathState(use = use, work = mutable.value.work, problem = problem, fault = fault)
    }

    private fun present(fresh: BathQuote, problem: BathProblem? = null, fault: BathFault? = null) {
        shown = null
        receipt = null
        quote = fresh
        quotedAt = now()
        mutable.value = BathState(preview = fresh.preview, work = mutable.value.work, problem = problem, fault = fault)
    }

    /** Every failure names its place. A report without a code cannot be acted on. */
    private fun failed(problem: BathProblem, fault: BathFault) {
        quote = null
        mutable.value = mutable.value.copy(preview = null, problem = problem, fault = fault)
    }

    private suspend fun operation(work: BathWork, block: suspend () -> Unit) {
        mutable.value = mutable.value.copy(work = work, problem = null, fault = null)
        access.waterStep = null
        try {
            if (!access.connectedTo(login)) throw WalletOwnerMismatch()
            block()
        } catch (_: TimeoutCancellationException) {
            currentCoroutineContext().ensureActive()
            failed(BathProblem.TIMEOUT, BathFault(listOfNotNull(access.waterStep?.code, "TIMEOUT").joinToString("-")))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: WalletOwnerMismatch) {
            shown = null
            mutable.value = BathState(problem = BathProblem.IDENTITY,
                fault = BathFault(listOfNotNull(access.waterStep?.code, "ACCOUNT").distinct().joinToString("-")))
        } catch (failure: WaterStorageFailure) {
            failed(BathProblem.STORAGE, BathFault(failure.code))
        } catch (stop: BathStop) {
            failed(stop.problem, BathFault(stop.code))
        } catch (error: IllegalArgumentException) {
            // Only the lookup itself can say that a code belongs to no known device.
            failed(if (access.waterStep == BathStep.DEVICE && !mutable.value.unresolved) BathProblem.DEVICE
                else BathProblem.UNCONFIRMED, error.bathFault(access.waterStep))
        } catch (error: Exception) {
            failed(error.bathProblem(), error.bathFault(access.waterStep))
        } finally {
            mutable.value = mutable.value.copy(work = null)
        }
    }

    override suspend fun inspect(reference: BathReference) {
        val ticket = generation
        mutex.withLock {
            if (ticket != generation) return
            operation(BathWork.INSPECTING) {
                quote = null
                mutable.value = mutable.value.copy(preview = null)
                if (recover() || ticket != generation) return@operation
                show(null)
                val fresh = access.quote(login, reference)
                if (ticket == generation) present(fresh)
            }
        }
    }

    override suspend fun checkOrder(manual: Boolean) {
        if (!mutex.tryLock()) return
        try {
            operation(BathWork.CHECKING) {
                if (!recover(manual) && mutable.value.unresolved) show(null)
            }
            // A passive lookup failure is not evidence of a start/stop. Keep faults on
            // explicit checks and on every unresolved mark, including an unreadable journal.
            val checked = mutable.value
            if (!manual && !checked.unresolved && checked.problem in setOf(
                    BathProblem.NETWORK, BathProblem.UNCONFIRMED, BathProblem.DEVICE,
                    BathProblem.TIMEOUT, BathProblem.SERVICE, BathProblem.REJECTED,
                )) mutable.value = checked.copy(problem = null, fault = null)
        } finally { mutex.unlock() }
    }

    private fun unknown(mark: WaterMark) {
        show(BathUse(mark.device, if (mark.ending) BathStage.END_UNKNOWN else BathStage.START_UNKNOWN), mark)
    }

    private fun conflict(orders: Int, detail: String = "") = show(BathUse("", BathStage.OTHER),
        problem = BathProblem.OTHER_ORDER, fault = BathFault("ORDERS-OTHER-$orders$detail"))

    /** Even an empty active list cannot clear a timed-out create or prove that a valve closed. */
    private suspend fun recover(manual: Boolean = false): Boolean {
        val mark = journal.read()
        if (mark != null) {
            if (shown != mark || mutable.value.use == null) unknown(mark)
            if (mark.order.isNotEmpty()) {
                bill(mark, manual)
                return true
            }
        }
        val current = read(BathStep.ORDERS) { getStaffConsuming() }
        // Some project responses also contain completed history. Never use it
        // to settle a local request or to authorize a new transaction.
        if (mark == null && mutable.value.work == BathWork.CHECKING && current.isNotEmpty() &&
            current.all { it.recognized() && (it.isTerminal || it.status == "cancelled") }
        ) return false
        if (current.isEmpty()) {
            if (mark != null && manual) {
                unknown(mark)
                val candidate = access.relatedReceipt(login, mark, now())
                if (candidate != null) {
                    show(BathUse(mark.device, BathStage.REVIEW_RECEIPT, candidate.fee, true, candidate.time), mark)
                    receipt = candidate
                }
            }
            return mark != null
        }
        val item = current.singleOrNull()
        if (item == null || !item.recognized() || item.isTerminal ||
            (mark != null && (mark.device != item.deviceId || !item.sameNetwork(mark)))) {
            conflict(current.size, item?.oddities(mark).orEmpty())
            return true
        }
        val recovered = WaterMark(item.deviceId, item.netType.takeIf { it != UNREPORTED_NETWORK }
            ?: mark?.network ?: UNREPORTED_NETWORK, item.orderId)
        journal.replace(mark, recovered)
        unknown(recovered)
        bill(recovered, manual)
        return true
    }

    override suspend fun confirmReceipt(use: BathUse) {
        if (!mutex.tryLock()) return
        try {
            val candidate = receipt ?: return
            val mark = shown ?: return
            val ticket = generation
            if (use !== mutable.value.use || use.stage != BathStage.REVIEW_RECEIPT) return
            operation(BathWork.CHECKING) {
                check(mark == journal.read())
                unknown(mark)
                val fresh = access.relatedReceipt(login, mark, now())
                check(fresh != null && fresh.sameAs(candidate))
                check(read(BathStep.ORDERS) { getStaffConsuming() }.isEmpty() && read(BathStep.PENDING) { queryPendingOrders() }.isEmpty())
                if (generation != ticket || !access.connectedTo(login)) return@operation
                journal.replace(mark, null)
                show(BathUse(mark.device, BathStage.FINISHED, fresh.fee, true))
            }
        } finally { mutex.unlock() }
    }

    private suspend fun bill(mark: WaterMark, manual: Boolean = false): BathUse {
        val detail = read(BathStep.BILL) { getConsumeRecordById(mark.order) }
        if (!detail.matches(mark)) {
            unknown(mark)
            throw BathStop(BathProblem.UNCONFIRMED, "BILL-MISMATCH" + detail.oddities(mark))
        }
        val phase = when (detail.status) {
            "consuming" -> if (mark.ending && !manual && mutable.value.use?.canEnd != true) {
                BathStage.END_UNKNOWN
            } else BathStage.ACTIVE
            "waiting_start", "created" -> if (mark.ending) BathStage.END_UNKNOWN else BathStage.WAITING_START
            "prepare_pay", "waiting_pay" -> BathStage.NEED_PAY
            "finished" -> if (detail.reportedPayFen != null) BathStage.FINISHED else BathStage.SETTLING
            "cancled", "cancelled" -> BathStage.CANCELLED
            "refund" -> BathStage.REFUND
            else -> if (mark.ending) BathStage.END_UNKNOWN else BathStage.START_UNKNOWN
        }
        val use = BathUse(mark.device, phase, detail.reportedPayFen,
            walletPayment = detail.reportedChannel in setOf("balance", "1"))
        if (use.terminal) journal.replace(mark, null)
        show(use, mark.takeUnless { use.terminal })
        return use
    }

    /**
     * A status request to the controller. Real services answer it with nothing, a sentence or an error and
     * still take the order, so no answer is worth stopping for. Only a lost login is.
     */
    private suspend fun nudge(request: suspend () -> DeviceInfo): DeviceInfo? = try {
        request()
    } catch (_: TimeoutCancellationException) {
        currentCoroutineContext().ensureActive()
        null
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (lost: WalletOwnerMismatch) {
        throw lost
    } catch (declined: WhxinnaApiException) {
        if (declined.requiresLogout) throw declined else null
    } catch (_: Exception) {
        null
    }

    private suspend fun permitted(ticket: Long, foreground: () -> Boolean): Boolean {
        currentCoroutineContext().ensureActive()
        return ticket == generation && foreground() && access.connectedTo(login)
    }

    /** If the foreground disappears during disk I/O, roll back only a provably unsent request. */
    private suspend fun <T : Any> dispatch(
        step: BathStep, previous: WaterMark?, next: WaterMark, ticket: Long, allowed: () -> Boolean,
        request: suspend WhxinnaApi.() -> T,
    ): T? {
        var dispatched = false
        withContext(NonCancellable) { journal.replace(previous, next) }
        try {
            unknown(next)
            if (!permitted(ticket, allowed)) return null
            return access.waterCall(login, step) {
                dispatched = true
                request()
            }
        } finally {
            if (!dispatched) {
                withContext(NonCancellable) { journal.replace(next, previous) }
                if (previous == null) show(null, problem = BathProblem.CHANGED,
                    fault = BathFault("${step.code}-UNSENT")) else unknown(previous)
            }
        }
    }

    /**
     * A signed refusal says that no order was made. Keeping its marker would block every later
     * shower, so drop it, but only after the service also reports no order in progress.
     */
    private suspend fun forgetRefusedStart(mark: WaterMark) {
        if (read(BathStep.ORDERS) { getStaffConsuming() }.isEmpty()) {
            withContext(NonCancellable) { journal.replace(mark, null) }
            show(null)
        }
        access.waterStep = BathStep.CREATE
    }

    /**
     * The wake reply decides only when it really describes this shower. Otherwise the device record, read
     * again now that the controller is awake, does. Busy or offline may be left over from the last shower,
     * so that is refreshed once. None of this sends a second device command.
     */
    private suspend fun unavailable(device: String, network: Int, woken: DeviceInfo?): BathStop? {
        fun DeviceInfo.verdict(step: String) = orderProblem()?.let { BathStop(it, statusCode(step)) }
        suspend fun record() = access.lookupWaterDevice(login, checkNotNull(BathReference.parse(device)))
        if (woken?.describes(device) == true) return woken.verdict("LIVE")
        val record = record()
        if (record.waterNetwork() != network) return BathStop(BathProblem.CHANGED, "LIVE-NET")
        val first = record.verdict("DEVICE") ?: return null
        if (first.problem != BathProblem.BUSY && first.problem != BathProblem.OFFLINE) return first
        val refreshed = nudge { access.waterCall(login, BathStep.REFRESH) { refreshDeviceStatus(device) } }
        if (refreshed?.describes(device) == true) return refreshed.verdict("REFRESH")
        return record().verdict("DEVICE")
    }

    override suspend fun start(preview: BathPreview, foreground: () -> Boolean) {
        if (!mutex.tryLock()) return
        try {
            val ticket = generation
            val accepted = quote ?: return
            if (preview !== accepted.preview || !preview.ready || !permitted(ticket, foreground)) return
            val originalTime = quotedAt
            quote = null
            operation(BathWork.STARTING) {
                mutable.value = mutable.value.copy(preview = null)
                // Leaving the page cancels quietly. A page that is still open must say why nothing happened.
                suspend fun left(): Boolean {
                    if (permitted(ticket, foreground)) return false
                    if (ticket == generation) failed(BathProblem.CHANGED, BathFault("START-LEFT"))
                    return true
                }
                if (recover() || left()) return@operation
                val device = preview.device.id
                val fresh = access.quote(login, checkNotNull(BathReference.parse(device)))
                if (left()) return@operation
                if (fresh.preview.block != null) {
                    present(fresh)
                    return@operation
                }
                val confirmedAt = now()
                val changed = if (confirmedAt - originalTime !in 0..QUOTE_TTL) "EXPIRED" else accepted.changedIn(fresh)
                if (changed != null) {
                    present(fresh, BathProblem.CHANGED, BathFault("QUOTE-$changed"))
                    return@operation
                }
                // This is the first device-facing request. Never probe a valve while scanning.
                val network = accepted.network
                val pay = if (accepted.payChannel.isEmpty()) emptyMap() else mapOf("pay_channel" to accepted.payChannel)
                val woken = nudge {
                    access.waterCall(login, BathStep.PROBE) {
                        collectGprsDeviceStatus(device, login.owner.wallet, network, pay)
                    }
                }
                if (left()) return@operation
                val stopped = unavailable(device, network, woken)
                if (left()) return@operation
                if (stopped != null) throw stopped
                if (recover() || left()) return@operation
                val mark = WaterMark(device, network, requestedAt = now())
                // The price was read again after the tap. A slow controller must not use up that time twice.
                val timely = { foreground() && now() - confirmedAt in 0..QUOTE_TTL }
                val created = try {
                    dispatch(BathStep.CREATE, null, mark, ticket, timely) {
                        createConsumeOrder(mapOf(
                            "device_id" to device, "send_to_device" to 1, "staff_id" to login.owner.wallet,
                            "act" to "consume", "net_type" to network, "port_name" to 0,
                        ) + (if (accepted.fromAccount) emptyMap() else mapOf("type" to "bath")) + pay)
                    } ?: return@operation
                } catch (refusal: WhxinnaApiException) {
                    if (refusal.refused) forgetRefusedStart(mark)
                    throw refusal
                }
                // A minimal create response supplies only a lookup key. No inferred status.
                val wrong = when {
                    !created.orderId.matches(waterOrderId) -> "ORDER"
                    created.deviceId != device -> "DEVICE"
                    created.reportedType !in setOf("", "bath") -> "TYPE"
                    created.bleStartCmd.isNotBlank() -> "BLE"
                    else -> null
                }
                if (wrong != null) throw BathStop(BathProblem.UNCONFIRMED, "START-REPLY-$wrong")
                val identified = mark.copy(order = created.orderId,
                    // The order exists. Follow the channel that it reports, or the stop button would be lost.
                    network = created.netType.takeIf { it in waterNetworks } ?: network)
                withContext(NonCancellable) { journal.replace(mark, identified) }
                unknown(identified)
                bill(identified)
            }
        } finally { mutex.unlock() }
    }

    override suspend fun end(use: BathUse, foreground: () -> Boolean) {
        if (!mutex.tryLock()) return
        try {
            val ticket = generation
            val mark = shown ?: return
            if (!use.canEnd || mutable.value.use !== use || !permitted(ticket, foreground)) return
            operation(BathWork.ENDING) {
                check(journal.read() == mark && mark.order.isNotEmpty() && use.deviceId == mark.device)
                if (!bill(mark, manual = true).canEnd || !permitted(ticket, foreground)) return@operation
                // Its own bill shows this order running, and the request names only this order and its device.
                // So the list of open orders is not asked: its rows differ from the bill, and no other order
                // can be ended by this request. Nothing there may keep the water on.
                val stopping = mark.copy(stops = mark.stops + 1)
                try {
                    dispatch(BathStep.END, mark, stopping, ticket, foreground) {
                        remoteEndConsumeOrder(mark.order, mark.device)
                    } ?: return@operation
                } catch (refusal: WhxinnaApiException) {
                    if (refusal.refused) {
                        // The water is still running and still billed. Offer the stop button again.
                        withContext(NonCancellable) { journal.replace(stopping, mark) }
                        // Refused because the shower had already ended is not a failure.
                        val after = bill(mark, manual = true)
                        if (after.terminal || after.stage == BathStage.SETTLING) return@operation
                        access.waterStep = BathStep.END
                    }
                    throw refusal
                }
                // Never treat the end acknowledgement, or an empty active list, as settlement.
                // The valve needs some seconds to report its final volume. Only the bill is read again.
                var settled = bill(stopping)
                repeat(SETTLE_READS) {
                    if (settled.stage != BathStage.END_UNKNOWN && settled.stage != BathStage.SETTLING) return@operation
                    delay(access.settlePauseMs)
                    if (!permitted(ticket, foreground)) return@operation
                    settled = bill(stopping)
                }
            }
        } finally { mutex.unlock() }
    }

    private companion object {
        const val QUOTE_TTL = 90_000L
        const val SETTLE_READS = 6
    }
}
