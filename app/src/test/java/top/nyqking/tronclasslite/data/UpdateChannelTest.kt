package top.nyqking.tronclasslite.data

import java.io.IOException
import java.net.URL
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateChannelTest {
    private val stableUrl = Store.DEFAULT_UPDATE_URL
    private val repo = "NielaoGanBu/usst-assistant"
    private val list = "https://api.github.com/repos/$repo/releases?per_page=20&page="
    private val hash = "ab".repeat(32)
    private val responses = mutableMapOf<String, String>()
    private val calls = mutableListOf<Pair<String, String?>>()
    private fun name(code: Int) = "3.2.3-preview.$code"
    private fun base(code: Int) = "https://github.com/$repo/releases/download/v${name(code)}"
    private fun apk(code: Int) = "TronClass-Lite-${name(code)}.apk"

    private fun stable(code: Int = 329, force: Boolean = false) = """
        {"versionCode":$code,"versionName":"3.2.3","sha256":"$hash","downloadUrl":"stable.apk","force":$force}
    """.trimIndent()

    private fun manifest(code: Int) = """
        {"versionCode":$code,"versionName":"${name(code)}","applicationId":"${UpdateChannel.PACKAGE}",
         "downloadUrl":"${base(code)}/${apk(code)}","sha256":"$hash","prerelease":true,"force":false}
    """.trimIndent()

    private fun digest(text: String) = MessageDigest.getInstance("SHA-256")
        .digest(text.toByteArray()).joinToString("") { "%02x".format(it) }

    private fun entry(code: Int, doc: String = manifest(code)): String {
        responses["${base(code)}/preview.json"] = doc
        fun asset(filename: String, sha: String) = """
            {"name":"$filename","state":"uploaded","digest":"sha256:$sha","browser_download_url":"${base(code)}/$filename"}
        """
        return """{"tag_name":"v${name(code)}","prerelease":true,"draft":false,
            "assets":[${asset("preview.json", digest(doc))},${asset(apk(code), hash)}]}"""
    }

    private fun check(
        previews: Boolean = true, code: Int = 329, version: String = "3.2.2",
        url: String = stableUrl, id: String = UpdateChannel.PACKAGE,
    ): UpdateCheckResult {
        calls.clear()
        return UpdateChannel.check(url, code, version, previews, id) { address, expected ->
            calls += address to expected
            val raw = responses[address] ?: throw IOException("simulated offline")
            if (expected != null) {
                UpdatePolicy.readBounded(raw.byteInputStream(), null, -1, UpdatePolicy.MAX_MANIFEST, expected)
            }
            UpdateDocument(raw, URL(address))
        }
    }

    private fun info(res: UpdateCheckResult) = (res as UpdateCheckResult.Available).info

    @Test fun offUsesOnlyTheWorkingStableManifestAndMigratesTheExactLegacyDefault() {
        responses[stableUrl] = stable(330)
        responses[list + 1] = "[${entry(331)}]"
        assertEquals("https://github.com/$repo/releases/latest/download/latest.json", stableUrl)
        val old = "https://ywcx.nyqking.top/lite/latest.json"
        for (url in listOf("", old, stableUrl)) {
            val chosen = info(check(previews = false, url = url))
            assertFalse(chosen.prerelease)
            assertEquals(330, chosen.versionCode)
            assertEquals(listOf(stableUrl to null), calls)
        }
        assertEquals("$old?mirror=1", Store.normalizeUrlKeepPath("$old?mirror=1"))
    }

    @Test fun optInRanksBothChannelsByStrictCodeAndChecksBothDigests() {
        responses[stableUrl] = stable(330)
        responses[list + 1] = "[${entry(331)},${entry(334)},${entry(332)}]"
        val result = info(check())
        assertEquals(334, result.versionCode)
        assertEquals(name(334), result.versionName)
        assertTrue(result.prerelease)
        assertFalse(result.force)
        assertEquals(hash, result.sha256)
        assertEquals("${base(334)}/preview.json" to digest(manifest(334)), calls.last())
        responses[stableUrl] = stable(335)
        assertEquals(335, info(check()).versionCode)
        assertEquals(2, calls.size)
        responses[stableUrl] = stable(330, force = true)
        assertTrue(info(check()).force)
        assertEquals(1, calls.size)
    }

    @Test fun ignoredDraftHistoricalBetaForeignOrIncompleteAssetsNeverBecomeCandidates() {
        responses[stableUrl] = stable()
        val good = entry(331)
        for (bad in listOf(
            good.replace("\"draft\":false", "\"draft\":true"),
            good.replace("\"prerelease\":true", "\"prerelease\":false"),
            good.replace("-preview.", "-beta."), good.replace("TronClass-Lite", "USST-Assistant"),
            good.replace("preview.json", "latest.json"), good.replace("github.com", "example.test"),
            good.replace("sha256:", "sha1:"), good.replace("uploaded", "new"),
            good.replace("preview.331", "preview.0331"), good.replace("preview.331", "preview.2100000000"),
        )) {
            responses[list + 1] = "[$bad]"
            assertTrue(bad, check() is UpdateCheckResult.UpToDate)
            assertEquals(2, calls.size)
        }
        for (id in listOf(UpdateChannel.PACKAGE + ".beta", UpdateChannel.PACKAGE + ".debug")) {
            assertTrue(check(id = id) is UpdateCheckResult.Failed)
            assertTrue(calls.isEmpty())
        }
    }

    @Test fun mismatchedManifestOrHashCannotHideACompatibleRunnerUp() {
        responses[stableUrl] = stable()
        val data = manifest(333)
        for (bad in listOf(
            data.replace(UpdateChannel.PACKAGE, UpdateChannel.PACKAGE + ".beta"),
            data.replace(hash, "ff".repeat(32)), data.replace("github.com", "another.test"),
            data.replace(":333", ":332"), data.replace("preview.333", "preview.334"),
        )) {
            responses[list + 1] = "[${entry(333, bad)},${entry(331)}]"
            assertEquals(331, info(check()).versionCode)
        }
        responses[list + 1] = "[${entry(333)}]"
        responses["${base(333)}/preview.json"] = data + " "
        assertTrue(check() is UpdateCheckResult.Failed)
    }

    @Test fun currentPreviewNeverDowngradesAndNextStableCanHaveSameBase() {
        responses[stableUrl] = stable()
        responses[list + 1] = "[${entry(330)}]"
        for (enabled in listOf(false, true)) {
            assertTrue(check(enabled, 330, name(330)) is UpdateCheckResult.UpToDate)
            responses[stableUrl] = stable(331)
            val final = info(check(enabled, 330, name(330)))
            assertFalse(final.prerelease)
            assertEquals(331, final.versionCode)
            assertEquals("3.2.3", final.versionName)
            fun install(id: String = UpdateChannel.PACKAGE, signer: String = "release", code: Long = 331L) =
                UpdatePolicy.checkIdentity(final, UpdateChannel.PACKAGE, 330L, setOf("release"),
                    id, code, "3.2.3", setOf(signer))
            install()
            assertThrows(ApiException::class.java) { install(id = UpdateChannel.PACKAGE + ".beta") }
            assertThrows(ApiException::class.java) { install(signer = "other") }
            assertThrows(ApiException::class.java) { install(code = 330L) }
            responses[stableUrl] = stable()
        }
        val git = "https://custom.test/latest"
        responses[git] = """{"tag_name":"v3.2.3","assets":[{"name":"TronClass-Lite-3.2.3.apk",
            "browser_download_url":"https://custom.test/new.apk","digest":"sha256:$hash"}]}"""
        assertEquals("3.2.3", info(check(false, 330, name(330), git)).versionName)
    }

    @Test fun stableRelease332UpgradesThePriorReleaseAndReservedPreviewExactlyOnce() {
        val url = "https://github.com/$repo/releases/download/v3.3.0/TronClass-Lite-3.3.0.apk"
        responses[stableUrl] = """
            {"versionCode":332,"versionName":"3.3.0","downloadUrl":"$url","sha256":"$hash","force":false}
        """.trimIndent()
        responses[list + 1] = "[${entry(330)}]"
        for (enabled in listOf(false, true)) {
            for ((code, version) in listOf(331 to "3.2.3", 330 to name(330))) {
                val update = info(check(enabled, code, version))
                assertEquals(332, update.versionCode)
                assertEquals("3.3.0", update.versionName)
                assertEquals(url, update.downloadUrl)
                assertFalse(update.prerelease)
                assertFalse(update.force)
                UpdatePolicy.checkIdentity(update, UpdateChannel.PACKAGE, code.toLong(), setOf("release"),
                    UpdateChannel.PACKAGE, 332L, "3.3.0", setOf("release"))
            }
            assertTrue(check(enabled, 332, "3.3.0") is UpdateCheckResult.UpToDate)
        }
    }

    @Test fun missingPreviewAndPartialFailuresKeepValidUpdatesWithoutFalseAllClear() {
        responses[stableUrl] = stable(330)
        assertEquals(330, info(check()).versionCode)
        responses[list + 1] = "[]"
        assertEquals(330, info(check()).versionCode)
        responses[stableUrl] = stable()
        assertTrue(check() is UpdateCheckResult.UpToDate)
        responses.remove(list + 1)
        assertTrue(check() is UpdateCheckResult.Failed)
        responses.clear()
        assertTrue(check() is UpdateCheckResult.Failed)
        responses[list + 1] = "[${entry(332)}]"
        assertEquals(332, info(check()).versionCode)
        assertThrows(CancellationException::class.java) {
            UpdateChannel.check(stableUrl, 329, "3.2.2", true, UpdateChannel.PACKAGE) { _, _ -> throw CancellationException() }
        }
    }

    @Test fun noImplicitFallbackFromCustomSourcesAndPreviewsRemainOptional() {
        val custom = "https://example.test/api/channel.json"
        responses[stableUrl] = stable(337)
        assertTrue(check(url = custom) is UpdateCheckResult.Failed)
        assertEquals(listOf(custom to null), calls)
        responses[custom] = stable(330)
        assertEquals("https://example.test/api/stable.apk", info(check(url = custom)).downloadUrl)
        assertEquals(listOf(custom to null), calls)
        responses[custom] = manifest(331).replace("false", "true")
        assertTrue(check(false, url = custom) is UpdateCheckResult.Failed)
        assertFalse(info(check(url = custom)).force)
        responses[custom] = manifest(331).replace(",\"prerelease\":true", "")
        assertTrue(check(false, url = custom) is UpdateCheckResult.Failed)
        responses[custom] = manifest(331).replace("-preview.", "-beta.")
        assertTrue(check(url = custom) is UpdateCheckResult.Failed)
        assertEquals(listOf(custom to null), calls)
    }

    @Test fun paginatedHistoryStopsAtTheKnownStable() {
        responses[stableUrl] = stable()
        responses[list + 1] = List(20) { "{}" }.joinToString(",", "[", "]")
        responses[list + 2] = "[${entry(332)}]"
        assertEquals(332, info(check()).versionCode)
        assertEquals(4, calls.size)
        responses[list + 1] = List(20) { """{"tag_name":"v3.2.3","prerelease":false}""" }.joinToString(",", "[", "]")
        assertTrue(check() is UpdateCheckResult.UpToDate)
        assertEquals(2, calls.size)
    }

    @Test fun previewInstallerRequiresSamePackageSignerExactVersionAndIncreasingCode() {
        val preview = info(UpdatePolicy.parse(manifest(330), URL(stableUrl), 329, "3.2.2", true))
        fun install(
            id: String = UpdateChannel.PACKAGE, code: Long = 330L, apkName: String = name(330),
            signer: String = "release", current: Long = 329L,
        ) = UpdatePolicy.checkIdentity(preview, UpdateChannel.PACKAGE, current, setOf("release"), id, code, apkName, setOf(signer))
        install()
        assertThrows(ApiException::class.java) { install(id = UpdateChannel.PACKAGE + ".beta") }
        assertThrows(ApiException::class.java) { install(signer = "beta") }
        assertThrows(ApiException::class.java) { install(current = 330L) }
        assertThrows(ApiException::class.java) { install(code = 332L) }
        assertThrows(ApiException::class.java) { install(apkName = "3.2.3") }
    }
}
