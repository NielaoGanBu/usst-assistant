package top.nyqking.wallet

import com.whxinna.kmp.model.DeviceInfo
import com.whxinna.kmp.model.WhxinnaApiException
import com.whxinna.kmp.network.BathAccount
import java.math.RoundingMode

internal class BathQuote(
    val preview: BathPreview,
    val network: Int = 0,
    private val ruleId: String = "",
    /** Empty when the service lists no payment methods. It then charges the account by its own order. */
    val payChannel: String = "balance",
    /** Tariffs from the account. That service generation knows the shower from the device itself. */
    val fromAccount: Boolean = false,
) {
    /** What differs from the quote that the person accepted. Null when nothing does. */
    fun changedIn(next: BathQuote): String? = when {
        !preview.ready || !next.preview.ready -> "READY"
        preview.device.id != next.preview.device.id || preview.device.name != next.preview.device.name ||
            preview.device.location != next.preview.device.location -> "DEVICE"
        network != next.network -> "NET"
        ruleId != next.ruleId -> "RULE"
        payChannel != next.payChannel || fromAccount != next.fromAccount -> "PAY"
        preview.terms != next.preview.terms -> "TERMS"
        else -> null
    }
}

internal fun DeviceInfo.waterProblem(): BathProblem? = when {
    status == 6 -> BathProblem.MAINTENANCE
    repairStatus != 0 -> BathProblem.REPAIR
    appointmentStatus == 2 -> BathProblem.RESERVED
    status == 3 -> BathProblem.OFFLINE
    consumeStatus == 2 -> BathProblem.BUSY
    statusMalformed || appointmentStatus !in 0..1 || consumeStatus !in 0..2 -> BathProblem.UNAVAILABLE
    !statusConfirmed -> BathProblem.INCOMPLETE_STATUS
    // Both values mean a working device. An explicit 0 is what current controllers send.
    status !in 0..1 -> BathProblem.UNAVAILABLE
    else -> null
}

/** An answer about exactly this shower that states its condition. Real wake replies are usually empty. */
internal fun DeviceInfo.describes(id: String) = deviceId == id && statusConfirmed && !statusMalformed &&
    consumeType in setOf("", "bath") && waterProblem() != BathProblem.UNAVAILABLE

/**
 * Whether to ask for water now. Only a stated reason stops the order. Values that the record leaves
 * out are for the service to judge: it takes or refuses the one order, as with its own application.
 */
internal fun DeviceInfo.orderProblem(): BathProblem? = waterProblem().takeUnless { it == BathProblem.INCOMPLETE_STATUS }

/** The reported numbers behind a status problem. No device or account value. */
internal fun DeviceInfo.statusCode(step: String) = step +
    (if (statusConfirmed) "-S$status-C$consumeStatus" else "-S?") + "-A$appointmentStatus-R$repairStatus"

/**
 * The channel that the service's own application would order on. A named primary channel comes first.
 * A device that also has Bluetooth (4) uses its other module. Several modules with NB-IoT (7) use 1.
 * Orders on 7 itself are not listed as open, so they could not be recovered and are not offered.
 * No implicit "network 1" fallback, no BLE, local commands or alternate transport retry.
 */
internal fun DeviceInfo.waterNetwork(): Int? {
    val modules = netModules
    val remote = modules.firstOrNull { it != 4 }
    val channel = when {
        primaryConsumeNetType != 0 && primaryConsumeNetType != 4 -> primaryConsumeNetType
        primaryConsumeNetType == 4 || (4 in modules && modules.size > 1) -> remote
        7 in modules && modules.size > 1 -> 1
        netType != 0 -> netType
        else -> modules.singleOrNull()
    }
    return channel?.takeIf { it in waterNetworks }
}

// Like the upstream room finder, ask only for showers in the exact room
// returned by the project. Do not search other rooms or use the first match.
private suspend fun WhxinnaWalletAccess.listedAsBath(
    login: WalletLogin.Connected, info: DeviceInfo,
): Boolean {
    if (listOf(info.buildingId, info.floorId, info.roomId).any { it.isBlank() || it == "0" }) return false
    val match = waterCall(login, BathStep.LISTING) {
        listRoomDevices(info.buildingId, info.floorId, info.roomId, type = "bath")
    }.singleOrNull { it.deviceId == info.deviceId } ?: return false
    return match.consumeType in setOf("", "bath") &&
        (match.roomId.isBlank() || match.roomId == info.roomId) &&
        (match.floorId.isBlank() || match.floorId == info.floorId) &&
        (match.buildingId.isBlank() || match.buildingId == info.buildingId)
}

/** A refusal here only means that this project keeps its tariffs per device. */
private suspend fun WhxinnaWalletAccess.bathAccount(login: WalletLogin.Connected): BathAccount? = try {
    waterCall(login, BathStep.ACCOUNT) { getBathAccount() }
} catch (error: WhxinnaApiException) {
    if (error.refused) null else throw error
}

/** The tariff, balance and coupons come from the account itself, as in the service's own application. */
private suspend fun WhxinnaWalletAccess.accountQuote(
    login: WalletLogin.Connected, info: DeviceInfo, device: BathDevice, network: Int, account: BathAccount,
): BathQuote {
    fun blocked(problem: BathProblem, code: String) =
        BathQuote(BathPreview(device, block = problem, fault = BathFault(code)))
    // Device type 0 is the water controller. Older projects describe it in words instead.
    val shower = info.consumeType == "bath" || (info.typeReported && info.deviceType == 0) || listedAsBath(login, info)
    if (!shower) return blocked(BathProblem.UNSUPPORTED, "DEVICE-TYPE-${info.deviceType}")
    val tariff = account.tariff(info.deviceType, info.groupId) ?: return blocked(BathProblem.PRICE,
        "RULE-T${info.deviceType}-G${info.groupId}-N${account.tariffs.count { it.deviceType == info.deviceType }}")
    val balance = account.balanceFen ?: return blocked(BathProblem.PAYMENT, "ACCOUNT-BALANCE")

    val offered = try {
        waterCall(login, BathStep.PAYMENT) { bathPayment(device.id) }
    } catch (error: WhxinnaApiException) {
        if (error.refused) null else throw error
    }
    if (offered?.balance == false) return blocked(BathProblem.PAYMENT, "PAY-BALANCE")

    val fen = tariff.price.movePointRight(2)
    val whole = fen.stripTrailingZeros().scale() <= 0
    val measure = when {
        tariff.timed -> "计时单位"
        else -> "升"
    }
    val unit = (if (tariff.per.compareTo(java.math.BigDecimal.ONE) == 0) measure else "${tariff.per.toPlainString()} $measure") +
        if (tariff.tiers > 1) "（首档）" else ""
    val terms = BathTerms(
        unitPriceFen = fen.setScale(0, RoundingMode.HALF_UP).toInt(), unit = unit,
        preDeductFen = tariff.prepaidFen, minimumFen = 0, balanceFen = balance,
        exactPrice = if (whole) null else tariff.price.toPlainString(), coupons = account.coupons,
    )
    // A coupon may cover the deposit. Only the service knows, so refuse here only when nothing can pay.
    val block = if (balance <= 0 && account.coupons == 0) {
        BathProblem.INSUFFICIENT
    } else if (waterCall(login, BathStep.PENDING) { queryPendingOrders() }.isNotEmpty()) {
        BathProblem.PENDING_PAY
    } else null
    return BathQuote(BathPreview(device, terms, block, block?.let { BathFault("ACCOUNT-${it.name}") }), network,
        "account-${tariff.deviceType}-${tariff.group}",
        // Name the balance only where the account could also be charged in another way.
        payChannel = if (offered != null && !offered.only) "balance" else "", fromAccount = true)
}

internal suspend fun WhxinnaWalletAccess.quote(
    login: WalletLogin.Connected, reference: BathReference,
): BathQuote {
    val info = lookupWaterDevice(login, reference)
    val device = describe(info)
    fun blocked(problem: BathProblem, code: String) =
        BathQuote(BathPreview(device, block = problem, fault = BathFault(code)))
    // A project name is a display label. The authenticated lookup above is scoped
    // by requestProject, which also rejects contradictory IDs before parsing.
    if (!info.projectConfirmed && waterCall(login, BathStep.DEVICE) { currentSession()?.projectInfo?.projectId.isNullOrBlank() }) {
        return blocked(BathProblem.PROJECT, "DEVICE-PROJECT")
    }
    if (info.consumeType.isNotBlank() && info.consumeType != "bath") return blocked(BathProblem.UNSUPPORTED, "DEVICE-TYPE")
    val network = info.waterNetwork() ?: return blocked(BathProblem.UNSUPPORTED,
        "DEVICE-NET-P${info.primaryConsumeNetType}-N${info.netType}-M${info.netModules.joinToString(".")}")
    // get_by_id may still describe the previous shower. A quote does not start
    // a device. Require an independent live check after the user confirms.
    when (val cached = info.waterProblem()) {
        null, BathProblem.BUSY, BathProblem.INCOMPLETE_STATUS, BathProblem.OFFLINE -> Unit
        else -> return blocked(cached, info.statusCode("DEVICE"))
    }

    val account = bathAccount(login)
    if (account != null && account.tariffs.isNotEmpty()) return accountQuote(login, info, device, network, account)

    val rule = waterCall(login, BathStep.RULE) {
        getDeviceChargeRule(device.id, checkNotNull(currentSession()).userInfo.staffGroupId)
    }
    // A project with only a project ID and its own HTTPS endpoint must
    // independently confirm the exact device in the tariff response.
    if (!info.projectConfirmed && !rule.echoedDeviceId) return blocked(BathProblem.PROJECT, "RULE-PROJECT")
    if (rule.deviceId != device.id) return blocked(BathProblem.PRICE, "RULE-DEVICE")
    if (rule.consumeType.isNotBlank() && rule.consumeType != "bath") return blocked(BathProblem.UNSUPPORTED, "RULE-TYPE")
    if (info.consumeType.isBlank() && !(info.typeReported && info.deviceType == 0) && !(rule.consumeType == "bath" && rule.echoedDeviceId) &&
        !listedAsBath(login, info)) {
        return blocked(BathProblem.UNSUPPORTED, "DEVICE-TYPE-${info.deviceType}")
    }
    val unit = when (rule.billingUnit) {
        "元/升", "元/L" -> "升"
        "元/分钟", "元/分" -> "分钟"
        "元/秒" -> "秒"
        "元/吨" -> "吨"
        "元/次" -> "次"
        else -> return blocked(BathProblem.PRICE, "RULE-UNIT")
    }
    if (rule.unitPriceFen <= 0 || rule.preDeductFen < 0 ||
        rule.minBalanceFen < 0) return blocked(BathProblem.PRICE, "RULE-AMOUNT")

    val methods = waterCall(login, BathStep.PAYMENT) { queryPayMethods(device.id, "bath") }
    val method = methods.singleOrNull { it.effectivePayChannel == "balance" }
        ?.takeIf { it.enabled && it.cardNo.isBlank() && it.consumeMode == 0 }
        ?: return blocked(BathProblem.PAYMENT, "PAY-BALANCE")
    val terms = BathTerms(rule.unitPriceFen, unit, rule.preDeductFen, rule.minBalanceFen, method.balanceFen)
    val block = if (terms.balanceFen < maxOf(terms.minimumFen, terms.preDeductFen, 1)) {
        BathProblem.INSUFFICIENT
    } else if (waterCall(login, BathStep.PENDING) { queryPendingOrders() }.isNotEmpty()) {
        BathProblem.PENDING_PAY
    } else null
    return BathQuote(BathPreview(device, terms, block, block?.let { BathFault("ACCOUNT-${it.name}") }), network, rule.id)
}
