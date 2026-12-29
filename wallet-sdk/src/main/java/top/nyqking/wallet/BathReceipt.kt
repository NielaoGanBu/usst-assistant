package top.nyqking.wallet

import com.whxinna.kmp.model.ConsumeOrder
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

/** A row that may be taken over without an earlier local record, so it must name a shower itself. */
internal fun ConsumeOrder.recognized() = orderId.matches(waterOrderId) &&
    deviceId.matches(Regex("[A-Za-z0-9_-]{1,64}")) && reportedType == "bath" &&
    (netType == UNREPORTED_NETWORK || netType in waterNetworks) && bleStartCmd.isBlank()

/**
 * The bill of an order this account already holds. The order number identifies it. Real bills often leave
 * out the device and the network, and refusing those would take the stop button away from running water.
 * A value that is present must still agree.
 */
internal fun ConsumeOrder.matches(mark: WaterMark) = orderId.matches(waterOrderId) && orderId == mark.order &&
    (deviceId.isBlank() || deviceId == mark.device) && reportedType in setOf("", "bath") &&
    sameNetwork(mark) && bleStartCmd.isBlank()

/** Names of the fields that keep a row from being used, for the diagnostic code. Never their values. */
internal fun ConsumeOrder.oddities(mark: WaterMark?): String = listOfNotNull(
    "ORDER".takeIf { !orderId.matches(waterOrderId) || !mark?.order.isNullOrEmpty() && orderId != mark?.order },
    "DEVICE".takeIf { if (mark == null) deviceId.isBlank() else deviceId.isNotBlank() && deviceId != mark.device },
    "TYPE".takeIf { reportedType != "bath" && (mark == null || reportedType.isNotEmpty()) },
    "NET".takeIf { if (mark == null) netType != UNREPORTED_NETWORK && netType !in waterNetworks else !sameNetwork(mark) },
    "BLE".takeIf { bleStartCmd.isNotBlank() },
).joinToString("") { "-$it" }

internal fun ConsumeOrder.sameNetwork(mark: WaterMark) =
    netType == UNREPORTED_NETWORK || mark.network == UNREPORTED_NETWORK || netType == mark.network

/** Order lists omit the device. A 32-digit order number is time (14), device (10) and sequence (8). */
private fun ConsumeOrder.isFor(device: String): Boolean {
    if (deviceId.isNotBlank()) return deviceId == device
    if (!orderId.matches(Regex("[0-9]{32}")) || !device.matches(Regex("[0-9]{1,10}"))) return false
    return orderId.substring(14, 24) == device.padStart(10, '0')
}

// Coupon, balance, or not stated in the short list.
private val ownChannels = setOf("", "0", "1", "balance")

internal class RelatedReceipt(val order: String, val time: String, val fee: Long) {
    fun sameAs(other: RelatedReceipt) = order == other.order && time == other.time && fee == other.fee
}

private val billTime = DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm:ss", Locale.ROOT)
    .withZone(ZoneOffset.ofHours(8))

/**
 * An unidentified create cannot be correlated by the active list after the shower has ended.
 * A dated record is a candidate for human review only. Never settle by timestamp alone.
 */
internal suspend fun WhxinnaWalletAccess.relatedReceipt(
    login: WalletLogin.Connected, mark: WaterMark, now: Long,
): RelatedReceipt? {
    if (mark.order.isNotEmpty() || mark.requestedAt <= 0 || now - mark.requestedAt < 60_000L) return null
    val start = Instant.ofEpochMilli(mark.requestedAt)
    val from = billTime.format(start)
    val to = billTime.format(start.plusSeconds(30))
    val rows = waterCall(login, BathStep.BILL) { listConsumeRecords(start = from, end = to) }
    val row = rows.singleOrNull() ?: return null
    if (!row.isFor(mark.device) || !row.matches(mark.copy(order = row.orderId)) ||
        row.reportedChannel !in ownChannels || row.status != "finished") return null
    val recorded = row.effectiveCreateAt
    if (recorded !in from..to || recorded.length != from.length ||
        runCatching { billTime.parse(recorded) }.isFailure) return null
    val amount = row.reportedPayFen ?: return null
    val confirmed = waterCall(login, BathStep.BILL) { getConsumeRecordById(row.orderId) }
    if (!confirmed.matches(mark.copy(order = row.orderId)) || confirmed.status != "finished" ||
        confirmed.reportedChannel !in ownChannels || confirmed.effectiveCreateAt != recorded ||
        confirmed.reportedPayFen != amount) return null
    return RelatedReceipt(row.orderId, recorded, amount)
}
