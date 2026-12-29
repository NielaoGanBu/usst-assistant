package top.nyqking.kb

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ShellGuardTest {
    private val pkg = "top.nyqking.tronclasslite"
    private val uid = 10_234
    private val keeper = "$pkg/top.nyqking.kb.QuietKeeper"

    @Test fun onlyThisAppsOwnLimitsAreLifted() {
        for (sdk in 26..37) {
            val commands = ShellCommands.allow(pkg, uid, sdk)
            assertTrue(commands.all { c -> c.any { it.removePrefix("+") == pkg || it == keeper } })
            assertEquals(sdk >= 28, commands.any { "RUN_ANY_IN_BACKGROUND" in it })
            assertEquals(sdk in 31..32, commands.any { "SCHEDULE_EXACT_ALARM" in it })
            assertEquals(sdk >= 33, commands.any { "android.permission.POST_NOTIFICATIONS" in it })
            assertEquals(1, commands.count { "allow_listener" in it })
        }
    }

    @Test fun cloneAppsAreHandledInTheirOwnUser() {
        val clone = 999 * 100_000 + 10_234
        val commands = ShellCommands.allow(pkg, clone, 36)
        assertTrue(listOf("cmd", "notification", "allow_listener", keeper, "999") in commands)
        assertTrue(commands.filter { "--user" in it }.all { it[it.indexOf("--user") + 1] == "999" })
    }

    @Test fun anythingButAPlainPackageAndAppUidIsRefused() {
        for (bad in listOf("", "a", "a.b;reboot", "a.b c.d", "--user", "a..b", "a.b/c", "+a.b")) {
            assertThrows(IllegalArgumentException::class.java) { ShellCommands.allow(bad, uid, 36) }
        }
        for (bad in listOf(0, 1000, 2000, 90_001, 100_000)) {
            assertThrows(IllegalArgumentException::class.java) { ShellCommands.allow(pkg, bad, 36) }
        }
    }
}
