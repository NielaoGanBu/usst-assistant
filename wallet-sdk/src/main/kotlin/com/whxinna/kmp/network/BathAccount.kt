package com.whxinna.kmp.network

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.math.BigDecimal

/** One tariff from the user's own record. It applies to a device type within a device group. */
internal data class BathTariff(
    val deviceType: Int, val group: Int, val prepaidFen: Int,
    val price: BigDecimal, val per: BigDecimal, val timed: Boolean, val tiers: Int,
)

/** [only] means that the service lists nothing else, so an order needs no choice of its own. */
internal data class BathPayment(val balance: Boolean, val only: Boolean)

internal data class BathAccount(val balanceFen: Int?, val coupons: Int, val tariffs: List<BathTariff>) {
    /**
     * The tariff for exactly this type and group. Another group is accepted only when every tariff
     * of the type reads the same, so that a price shown to the user is never a guess.
     */
    fun tariff(type: Int, group: Int): BathTariff? {
        val same = tariffs.filter { it.deviceType == type }
        return same.filter { it.group == group }.distinct().singleOrNull()
            ?: same.takeIf { rows -> rows.none { it.group == group } }?.map { it.copy(group = group) }?.distinct()?.singleOrNull()
    }
}

private val decimal = Regex("[0-9]{1,9}(?:[.][0-9]{1,8})?")

private fun JsonObject.text(key: String) = (get(key) as? JsonPrimitive)?.contentOrNull?.trim()
private fun JsonObject.number(key: String): BigDecimal? = text(key)?.takeIf(decimal::matches)?.toBigDecimal()
private fun JsonObject.whole(key: String): Int? = text(key)?.toIntOrNull()

internal fun parseBathAccount(obj: JsonObject) = BathAccount(
    balanceFen = obj.explicitFen("balance")?.takeIf { it <= Int.MAX_VALUE }?.toInt(),
    coupons = obj.whole("cash_coupon_count")?.coerceAtLeast(0) ?: 0,
    tariffs = ((obj["ChargeRules"] ?: obj["charge_rules"]) as? JsonArray).orEmpty().mapNotNull { row ->
        val rule = row as? JsonObject ?: return@mapNotNull null
        val units = (rule["charge_units"] as? JsonArray).orEmpty().mapNotNull { it as? JsonObject }
        val first = units.firstOrNull() ?: return@mapNotNull null
        BathTariff(
            deviceType = rule.whole("device_type") ?: return@mapNotNull null,
            group = if ("device_group_id" in rule) rule.whole("device_group_id") ?: return@mapNotNull null else 0,
            prepaidFen = if ("charge_money" in rule) {
                rule.explicitFen("charge_money")?.takeIf { it <= Int.MAX_VALUE }?.toInt() ?: return@mapNotNull null
            } else 0,
            price = first.number("price")?.takeIf { it.signum() > 0 }?.stripTrailingZeros() ?: return@mapNotNull null,
            per = (first.number("value")?.takeIf { it.signum() > 0 } ?: BigDecimal.ONE).stripTrailingZeros(),
            timed = rule.text("charge_option") == "timing",
            tiers = units.size,
        )
    },
)
