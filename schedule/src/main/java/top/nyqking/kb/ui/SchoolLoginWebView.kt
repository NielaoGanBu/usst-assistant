package top.nyqking.kb.ui

import android.content.Context
import android.view.View
import android.view.ViewStructure
import android.view.autofill.AutofillManager
import android.webkit.WebView
import java.net.URI
import top.nyqking.kb.CampusSession

/** Narrower than the navigation allow-list. No HTTP upgrade, broker, service or arbitrary auth path. */
internal fun isSchoolPasswordPage(url: String?): Boolean = runCatching {
    val uri = URI(url ?: return false).parseServerAuthority()
    uri.scheme == "https" && uri.rawAuthority in setOf("ids6.usst.edu.cn", "ids6.usst.edu.cn:443") &&
        uri.rawPath == "/authserver/login" && uri.rawFragment == null
}.getOrDefault(false)

fun schoolAutofillAvailable(context: Context): Boolean = runCatching {
    val manager = context.getSystemService(AutofillManager::class.java)
    manager != null && manager.isAutofillSupported && manager.isEnabled
}.getOrDefault(false)

/** The OS and WebView handle the form. No native fields, JavaScript bridge, or credential callbacks. */
class SchoolLoginWebView(context: Context, private val schoolLogin: Boolean) : WebView(context) {
    constructor(context: Context) : this(context, schoolLogin = false)

    private var committedLogin = false
    private var pageFailed = false

    init {
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
    }

    private var stopObserving: (() -> Unit)? = null

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (schoolLogin) stopObserving = CampusSession.observeSchoolAutofill(context) {
            if (committedLogin && !CampusSession.schoolAutofillEnabled(context)) blockSchoolAutofill()
        }
    }

    override fun onDetachedFromWindow() {
        stopObserving?.invoke()
        stopObserving = null
        blockSchoolAutofill()
        super.onDetachedFromWindow()
    }

    fun blockSchoolAutofill(failed: Boolean = pageFailed) {
        pageFailed = failed
        val wasEnabled = committedLogin
        committedLogin = false
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        if (wasEnabled) runCatching { context.getSystemService(AutofillManager::class.java)?.cancel() }
    }

    fun schoolPageCommitted(page: String?) {
        if (!schoolLogin || pageFailed || page != url || !isSchoolPasswordPage(page) ||
            !CampusSession.schoolAutofillEnabled(context) || !schoolAutofillAvailable(context)
        ) {
            blockSchoolAutofill(pageFailed)
            return
        }
        committedLogin = true
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_YES
    }

    fun schoolPageChanged(page: String?) {
        if (!isSchoolPasswordPage(page)) blockSchoolAutofill(pageFailed)
    }

    // Importance alone is only a hint on newer Android versions. Also gate manual requests
    // and the virtual HTML hierarchy, rechecking consent and origin at the point of use.
    private fun canOfferForm() = committedLogin && isSchoolPasswordPage(url) &&
        CampusSession.schoolAutofillEnabled(context) && schoolAutofillAvailable(context)

    override fun dispatchProvideAutofillStructure(structure: ViewStructure, flags: Int) {
        if (canOfferForm()) super.dispatchProvideAutofillStructure(structure, flags)
    }

    override fun onProvideAutofillVirtualStructure(structure: ViewStructure, flags: Int) {
        if (canOfferForm()) super.onProvideAutofillVirtualStructure(structure, flags)
    }
}
