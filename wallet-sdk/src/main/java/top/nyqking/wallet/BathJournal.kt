package top.nyqking.wallet

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal val waterNetworks = setOf(1, 5, 6, 16, 32, 64, 80)
internal val waterOrderId = Regex("[A-Za-z0-9._-]{1,128}")

/** The service did not say which network carried the order. */
internal const val UNREPORTED_NETWORK = 0

/** A recovery reference, never a replayable request. No code, address, credential or payment data. */
internal data class WaterMark(
    val device: String,
    val network: Int,
    val order: String = "",
    val stops: Int = 0,
    val requestedAt: Long = 0,
) {
    init {
        require(device.matches(Regex("[A-Za-z0-9_-]{1,64}")) &&
            (network == UNREPORTED_NETWORK || network in waterNetworks))
        require(order.isEmpty() || order.matches(waterOrderId))
        require(stops >= 0 && (stops == 0 || order.isNotEmpty()) && requestedAt >= 0)
    }

    val ending get() = stops > 0
    fun encode() = listOf("1", device, network, order, stops, requestedAt).joinToString("|")
    override fun toString() = "WaterMark(redacted)"

    companion object {
        fun decode(value: String): WaterMark {
            val fields = value.split('|')
            require(fields.size == 6 && fields[0] == "1")
            return WaterMark(fields[1], fields[2].toInt(), fields[3], fields[4].toInt(), fields[5].toLong())
        }
    }
}

/** [code] says whether reading or writing failed, and the kind of error. Never a stored value. */
internal class WaterStorageFailure(val code: String) : Exception()

internal class BathJournal(private val store: WhxinnaSessionPersistence, private val owner: WalletId) {
    suspend fun read(): WaterMark? = disk("STORE-READ") { store.readWater(owner)?.let(WaterMark::decode) }

    suspend fun replace(old: WaterMark?, new: WaterMark?) = disk("STORE-WRITE") {
        // Also guards against overlapping wallet instances during activity recreation.
        check(store.replaceWater(owner, old?.encode(), new?.encode()))
    }

    private suspend fun <T> disk(code: String, block: () -> T): T = try {
        withContext(Dispatchers.IO) { block() }
    } catch (e: CancellationException) {
        throw e
    } catch (error: Exception) {
        throw WaterStorageFailure(code + "-" + error.javaClass.simpleName.filter(Char::isLetter).take(40).ifEmpty { "ERROR" })
    }
}
