import Foundation

/// 本人账户里的一条计费规则，按设备类型和设备分组生效。
struct BathTariff: Equatable {
    var deviceType: Int, group: Int, prepaidFen: Int
    var price: Decimal, per: Decimal, timed: Bool, tiers: Int
}

/// only 表示住理没有列出别的付款方式，下单时就不用指明。
struct BathPayment: Equatable { var balance: Bool; var only: Bool }

/// 账户自己的余额、券和计费规则。有的项目按设备查不到规则，只有这里有。
struct BathWallet: Equatable {
    var balanceFen: Int?, coupons: Int, tariffs: [BathTariff]

    init(_ value: RawJSON) {
        balanceFen = value.exactFen("balance")
        coupons = max(0, value["cash_coupon_count"]?.int ?? 0)
        tariffs = ((value["ChargeRules"] ?? value["charge_rules"])?.items ?? []).compactMap(BathTariff.init)
    }

    /// 只认类型和分组都对得上的规则。分组没列出来时，同类型规则必须完全一样才能用，绝不猜价格。
    func tariff(type: Int, group: Int) -> BathTariff? {
        let same = tariffs.filter { $0.deviceType == type }
        let exact = same.filter { $0.group == group }
        let rows = exact.isEmpty ? same.map { row in var row = row; row.group = group; return row } : exact
        guard let first = rows.first, rows.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
}

extension BathTariff {
    /// 缺字段或写坏的规则整条作废，不能当成免费。
    init?(_ rule: RawJSON) {
        let units = (rule["charge_units"]?.items ?? []).filter(\.isObject)
        guard let first = units.first, let type = rule["device_type"]?.int, let price = first["price"]?.amount, price > 0 else { return nil }
        var group = 0, prepaid = 0
        if rule.has("device_group_id") { guard let value = rule["device_group_id"]?.int else { return nil }; group = value }
        if rule.has("charge_money") { guard let value = rule.exactFen("charge_money") else { return nil }; prepaid = value }
        let per = first["value"]?.amount ?? 1
        self.init(deviceType: type, group: group, prepaidFen: prepaid, price: price, per: per > 0 ? per : 1,
                  timed: rule["charge_option"]?.content?.trimmed == "timing", tiers: units.count)
    }
}

extension RawJSON {
    var amount: Decimal? {
        content.map(\.trimmed).flatMap { $0.matches("[0-9]{1,9}(?:[.][0-9]{1,8})?") ? Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) : nil }
    }

    /// 这一行是不是能用的账户余额。绑卡和免密扣款都不算。
    var isUsableBalance: Bool {
        let name = (self["name"] ?? self["pay_channel_name"])?.content ?? ""
        guard name.isBlank ? ["1", "balance"].contains(self["pay_channel"]?.content) : name == "balance" else { return false }
        return [self, self["extensions"]].compactMap { $0 }.filter(\.isObject).allSatisfy {
            (!$0.has("enabled") || ["true", "1"].contains($0["enabled"]?.content))
                && (!$0.has("is_hidden") || ["false", "0"].contains($0["is_hidden"]?.content))
                && ($0["card_no"]?.content ?? "").isBlank
        }
    }

    /// 这一单最后花了多少。按量计费可能有不足一分的零头，账单会四舍五入。
    var billFen: Int? {
        guard has("consume_money") else { return exactFen("pay_money_fen", "pay_money") }
        guard let text = self["consume_money"]?.content, text.matches("[0-9]{1,12}(?:[.][0-9]{1,8})?"), let amount = Decimal(string: text) else { return nil }
        return (amount * 100).rounded
    }
}

extension Decimal {
    /// 四舍五入成整数。
    var rounded: Int {
        var value = self, result = Decimal()
        NSDecimalRound(&result, &value, 0, .plain)
        return NSDecimalNumber(decimal: result).intValue
    }
}
