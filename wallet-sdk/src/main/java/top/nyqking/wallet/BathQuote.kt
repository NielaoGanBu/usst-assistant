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
) {
    fun unchanged(next: BathQuote): Boolean = preview.ready && next.preview.ready &&
        network == next.network && ruleId == next.ruleId && payChannel == next.payChannel && preview.terms == next.preview.terms &&
        preview.device.id == next.preview.device.id && preview.device.name == next.preview.device.name &&
        preview.device.location == next.preview.device.location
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

internal fun DeviceInfo.liveProblem(id: String, channel: Int): BathProblem? {
    // A bare acknowledgement names neither a device nor a state. It permits the same single
    // read as a partial reply, and is still not evidence that the shower is available.
    if (deviceId.isBlank() && !statusMalformed && status == 0 && consumeStatus == 0 &&
        consumeType.isBlank() && waterNetworkUnreported) return BathProblem.INCOMPLETE_STATUS
    if (deviceId != id) return BathProblem.DEVICE
    if (consumeType !in setOf("", "bath")) return BathProblem.UNSUPPORTED
    val problem = waterProblem()
    if (problem != null && problem != BathProblem.INCOMPLETE_STATUS) return problem
    // Status-only replies can omit radio metadata. Never accept a different channel.
    if (!waterNetworkUnreported) {
        if (waterNetwork() != channel) return BathProblem.UNSUPPORTED
    }
    return problem
}

private val DeviceInfo.waterNetworkUnreported: Boolean
    get() = netType == 0 && primaryConsumeNetType == 0 && netModule.isBlank()

/** No implicit "network 1" fallback and no BLE, local commands or alternate transport retry. */
internal fun DeviceInfo.waterNetwork(): Int? {
    val channel = preferredConsumeNetType
    if (channel !in waterNetworks) return null
    if (primaryConsumeNetType == 4 && channel !in netModules) return null
    if (channel != primaryConsumeNetType && channel != netType && channel !in netModules) return null
    if (netModules.isNotEmpty() && channel !in netModules) return null
    return channel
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
        waterCall(login, BathStep.PAYMENT) { offersBathBalance(device.id) }
    } catch (error: WhxinnaApiException) {
        if (error.refused) null else throw error
    }
    if (offered == false) return blocked(BathProblem.PAYMENT, "PAY-BALANCE")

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
    return BathQuote(BathPreview(device, terms, block), network,
        "account-${tariff.deviceType}-${tariff.group}", if (offered == true) "balance" else "")
}

internal suspend fun WhxinnaWalletAccess.quote(
    login: WalletLogin.Connected, reference: BathReference,
): BathQuote {
    val info = lookupWaterDevice(login, reference)
    val device = describe(info)
    fun blocked(problem: BathProblem, code: String? = null) =
        BathQuote(BathPreview(device, block = problem, fault = code?.let { BathFault(it) }))
    // A project name is a display label. The authenticated lookup above is scoped
    // by requestProject, which also rejects contradictory IDs before parsing.
    if (!info.projectConfirmed && waterCall(login, BathStep.DEVICE) { currentSession()?.projectInfo?.projectId.isNullOrBlank() }) {
        return blocked(BathProblem.PROJECT)
    }
    if (info.consumeType.isNotBlank() && info.consumeType != "bath") return blocked(BathProblem.UNSUPPORTED, "DEVICE-TYPE")
    val network = info.waterNetwork() ?: return blocked(BathProblem.UNSUPPORTED,
        "DEVICE-NET-P${info.primaryConsumeNetType}-N${info.netType}-M${info.netModules.joinToString(".")}")
    // get_by_id may still describe the previous shower. A quote does not start
    // a device. Require an independent live check after the user confirms.
    when (val cached = info.waterProblem()) {
        null, BathProblem.BUSY, BathProblem.INCOMPLETE_STATUS, BathProblem.OFFLINE -> Unit
        else -> return blocked(cached)
    }

    val account = bathAccount(login)
    if (account != null && account.tariffs.isNotEmpty()) return accountQuote(login, info, device, network, account)

    val rule = waterCall(login, BathStep.RULE) {
        getDeviceChargeRule(device.id, checkNotNull(currentSession()).userInfo.staffGroupId)
    }
    // A project with only a project ID and its own HTTPS endpoint must
    // independently confirm the exact device in the tariff response.
    if (!info.projectConfirmed && !rule.echoedDeviceId) return blocked(BathProblem.PROJECT)
    if (rule.deviceId != device.id) return blocked(BathProblem.PRICE)
    if (rule.consumeType.isNotBlank() && rule.consumeType != "bath") return blocked(BathProblem.UNSUPPORTED)
    if (info.consumeType.isBlank() && !(info.typeReported && info.deviceType == 0) && !(rule.consumeType == "bath" && rule.echoedDeviceId) &&
        !listedAsBath(login, info)) {
        return blocked(BathProblem.UNSUPPORTED)
    }
    val unit = when (rule.billingUnit) {
        "元/升", "元/L" -> "升"
        "元/分钟", "元/分" -> "分钟"
        "元/秒" -> "秒"
        "元/吨" -> "吨"
        "元/次" -> "次"
        else -> return blocked(BathProblem.PRICE)
    }
    if (rule.unitPriceFen <= 0 || rule.preDeductFen < 0 ||
        rule.minBalanceFen < 0) return blocked(BathProblem.PRICE)

    val methods = waterCall(login, BathStep.PAYMENT) { queryPayMethods(device.id, "bath") }
    val method = methods.singleOrNull { it.effectivePayChannel == "balance" }
        ?.takeIf { it.enabled && it.cardNo.isBlank() && it.consumeMode == 0 }
        ?: return blocked(BathProblem.PAYMENT)
    val terms = BathTerms(rule.unitPriceFen, unit, rule.preDeductFen, rule.minBalanceFen, method.balanceFen)
    val block = if (terms.balanceFen < maxOf(terms.minimumFen, terms.preDeductFen, 1)) {
        BathProblem.INSUFFICIENT
    } else if (waterCall(login, BathStep.PENDING) { queryPendingOrders() }.isNotEmpty()) {
        BathProblem.PENDING_PAY
    } else null
    return BathQuote(BathPreview(device, terms, block), network, rule.id)
}
