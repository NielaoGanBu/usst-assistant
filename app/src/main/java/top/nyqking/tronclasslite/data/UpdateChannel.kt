package top.nyqking.tronclasslite.data

import com.google.gson.JsonElement
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import java.net.URL
import kotlinx.coroutines.CancellationException

internal data class UpdateDocument(val text: String, val url: URL)

/** A custom source is one explicit document. Never mix it with requests to the official repository. */
internal object UpdateChannel {
    const val PACKAGE = "top.nyqking.tronclasslite"
    private const val REPO = "NielaoGanBu/usst-assistant"
    private const val RELEASES = "https://api.github.com/repos/$REPO/releases"
    private const val PAGE_SIZE = 20

    fun check(
        address: String, currentCode: Int, currentName: String, receivePreviews: Boolean, applicationId: String,
        get: (url: String, sha256: String?) -> UpdateDocument,
    ): UpdateCheckResult {
        val source = Store.normalizeUrlKeepPath(address)
        val official = source == Store.DEFAULT_UPDATE_URL
        if (official && applicationId != PACKAGE) {
            return UpdateCheckResult.Failed("此独立安装包不能覆盖安装正式通道的更新")
        }
        val stable = attempt {
            val doc = get(source, null)
            UpdatePolicy.parse(doc.text, doc.url, currentCode, currentName, !official && receivePreviews, applicationId)
        }
        if (!official || !receivePreviews) return stable

        val available = (stable as? UpdateCheckResult.Available)?.info
        if (available?.force == true) return stable
        val lastStable = available?.versionName ?: (stable as? UpdateCheckResult.UpToDate)?.latestVersionName
        val newer = attempt {
            val floor = maxOf(currentCode, available?.versionCode ?: 0)
            val candidates = previews(floor, lastStable, get)
            if (candidates.isEmpty()) return@attempt UpdateCheckResult.UpToDate(currentName, currentCode)
            // A mismatched manifest must not hide a valid runner-up. Bound extra downloads.
            for (candidate in candidates.take(3)) {
                val result = attempt {
                    val doc = get(candidate.manifest.url, candidate.manifest.hash)
                    UpdatePolicy.parse(doc.text, doc.url, currentCode, currentName, receivePreviews = true)
                }
                val info = (result as? UpdateCheckResult.Available)?.info ?: continue
                if (info.prerelease && info.versionName == candidate.name && info.versionCode == candidate.code &&
                    info.downloadUrl == candidate.apk.url && info.sha256 == candidate.apk.hash
                ) return@attempt result
            }
            throw ApiException("未能验证测试版清单和发布附件")
        }
        return when {
            newer is UpdateCheckResult.Available -> newer
            available != null -> stable
            stable is UpdateCheckResult.Failed -> stable
            newer is UpdateCheckResult.Failed -> UpdateCheckResult.Failed("正式版无更新，测试版检查失败，请稍后重试")
            else -> stable
        }
    }

    private inline fun attempt(check: () -> UpdateCheckResult): UpdateCheckResult = try {
        check()
    } catch (e: CancellationException) {
        throw e
    } catch (e: ApiException) {
        UpdateCheckResult.Failed(e.message ?: "更新清单无效")
    } catch (_: Exception) {
        UpdateCheckResult.Failed("无法连接更新服务器，请检查更新源或网络")
    }

    private data class Asset(val url: String, val hash: String)
    private data class Candidate(val name: String, val code: Int, val manifest: Asset, val apk: Asset)

    private fun previews(
        floor: Int, lastStable: String?, get: (String, String?) -> UpdateDocument,
    ): List<Candidate> {
        // The release workflow enforces increasing codes. Stop at the known stable release.
        val candidates = mutableListOf<Candidate>()
        for (page in 1..5) {
            val doc = get("$RELEASES?per_page=$PAGE_SIZE&page=$page", null)
            val releases = JsonParser.parseString(doc.text).asJsonArray
            val objects = releases.filter(JsonElement::isJsonObject).map { it.asJsonObject }
            objects.mapNotNullTo(candidates) { it.previewCandidate(floor) }
            val reachedStable = objects.any {
                it.string("tag_name") == "v$lastStable" && it["prerelease"]?.toString() == "false"
            }
            if (reachedStable || releases.size() < PAGE_SIZE || candidates.size >= 3 || (lastStable == null && candidates.isNotEmpty())) {
                return candidates.distinctBy { it.code }.sortedByDescending { it.code }
            }
        }
        throw ApiException("测试版列表过长，请稍后重试")
    }

    private val assetDigest = Regex("sha256:[0-9a-f]{64}")

    private fun JsonObject.previewCandidate(floor: Int): Candidate? {
        if (get("draft")?.toString() != "false" || get("prerelease")?.toString() != "true") return null
        val tag = string("tag_name")?.takeIf { it.startsWith("v") } ?: return null
        val name = tag.drop(1)
        val code = UpdatePolicy.previewCode(name)?.takeIf { it > floor } ?: return null
        val assets = get("assets")?.takeIf { it.isJsonArray }?.asJsonArray ?: return null
        fun asset(filename: String): Asset? {
            val url = "https://github.com/$REPO/releases/download/$tag/$filename"
            val item = assets.singleOrNull { it.isJsonObject && it.asJsonObject.string("name") == filename }
                ?.asJsonObject ?: return null
            if (item.string("state") != "uploaded" || item.string("browser_download_url") != url) return null
            val digest = item.string("digest")?.takeIf { it.matches(assetDigest) } ?: return null
            return Asset(url, digest.substringAfter(':'))
        }
        return Candidate(name, code, asset("preview.json") ?: return null, asset("TronClass-Lite-$name.apk") ?: return null)
    }

    private fun JsonObject.string(key: String): String? = get(key)
        ?.takeIf { it.isJsonPrimitive && it.asJsonPrimitive.isString }?.asString
}
