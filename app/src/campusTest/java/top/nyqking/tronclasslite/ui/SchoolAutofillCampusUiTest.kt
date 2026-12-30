package top.nyqking.tronclasslite.ui

import android.view.autofill.AutofillManager
import androidx.activity.ComponentActivity
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import top.nyqking.kb.CampusSession
import top.nyqking.tronclasslite.data.CourseTones

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w320dp-h568dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SchoolAutofillCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    @Test fun onlyVerifiedOwnerCanOptInAndServiceStatusIsRecheckedOnResume() {
        val context = ui.activity
        val prefs = context.getSharedPreferences("usst_sso", 0)
        val owner = "synthetic-account"
        val manager = shadowOf(checkNotNull(context.getSystemService(AutofillManager::class.java)))
        manager.setAutofillSupported(false)
        manager.setEnabled(false)
        val resume = mutableIntStateOf(0)
        ui.setContent {
            TronClassLiteTheme("auto", CourseTones()) { SchoolAutofillOption(owner, resume.intValue) }
        }
        val toggle = ui.onNode(hasText("允许系统密码管理器填充") and
            SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Switch))
        toggle.assertIsDisplayed().assertIsNotEnabled().assertIsOff()
        ui.onNodeWithText("核验本校账号后可开启", substring = true).assertIsDisplayed()
        ui.runOnIdle {
            prefs.edit().putString("classroom_profile", owner).putBoolean("verified_school_session", true).apply()
        }
        ui.onNodeWithText("当前不会填充", substring = true).assertIsDisplayed()
        toggle.assertIsOff().performClick().assertIsOn()
        ui.runOnIdle {
            assertTrue(CampusSession.schoolAutofillEnabled(context, owner))
            manager.setAutofillSupported(true)
            manager.setEnabled(true)
            resume.intValue++
        }
        toggle.assertIsOn()
        ui.onNodeWithText("是否提示取决于系统", substring = true).assertIsDisplayed()
        toggle.performClick().assertIsOff()
        assertFalse(prefs.contains("school_autofill_owner"))
        toggle.performClick().assertIsOn()
        ui.runOnIdle { CampusSession.clearBrowserSession(context) }
        toggle.assertIsNotEnabled().assertIsOff()
        assertFalse(prefs.contains("school_autofill_owner"))
    }
}
