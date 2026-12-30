package top.nyqking.tronclasslite.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import top.nyqking.tronclasslite.data.CourseTones

const val TabularNums = "tnum"

@Immutable
data class LitePalette(
    val dark: Boolean,
    val canvas: Color,
    val card: Color,
    val cardAlt: Color,
    val raised: Color,
    val wellStrong: Color,
    val primary: Color,
    val primaryPressed: Color,
    val primarySoft: Color,
    val onPrimary: Color,
    val accent: Color,
    val accentSoft: Color,
    val ink: Color,
    val ink2: Color,
    val ink3: Color,
    val inkDisabled: Color,
    val line: Color,
    val lineStrong: Color,
    val ok: Color,
    val okSoft: Color,
    val amber: Color,
    val amberFill: Color,
    val amberSoft: Color,
    val signal: Color,
    val signalSoft: Color,
    val signalGlow: Color,
    val onSignal: Color,
    val scrim: Color,
    val ivory: Color,
    val paperEdge: Color,
    val glass: Color,
    val glassTop: Color,
    val glassBottom: Color,
    val glassBorder: Color,
    val glassHighlight: Color,
    val dockLensTop: Color,
    val dockLensBottom: Color,
    val dockLensBorder: Color,
)

// Selected segments sit above the track in both themes, including on the OLED canvas.
internal val LitePalette.segmentFill: Color get() = if (dark) primary else card
internal val LitePalette.segmentInk: Color get() = if (dark) onPrimary else primary

private val LightPalette = LitePalette(
    dark = false,
    canvas = Color(0xFFF1F3F7),
    card = Color(0xFFFFFFFF),
    cardAlt = Color(0xFFE6E9F0),
    raised = Color(0xFFFFFFFF),
    wellStrong = Color(0xFFDCE0E9),
    primary = Color(0xFF1F3B6E),
    primaryPressed = Color(0xFF172E57),
    primarySoft = Color(0xFFE5ECF8),
    onPrimary = Color(0xFFFFFFFF),
    accent = Color(0xFF2356B8),
    accentSoft = Color(0xFFE5ECF8),
    ink = Color(0xFF10151F),
    ink2 = Color(0xFF465065),
    ink3 = Color(0xFF5C667A),
    inkDisabled = Color(0xFF98A2B3),
    line = Color(0x1410151F),
    lineStrong = Color(0x2410151F),
    ok = Color(0xFF146B40),
    okSoft = Color(0xFFE0F2E8),
    amber = Color(0xFF8A5000),
    amberFill = Color(0xFFE39A1C),
    amberSoft = Color(0xFFFBF0DC),
    signal = Color(0xFFC1331A),
    signalSoft = Color(0xFFFCEDE9),
    signalGlow = Color(0x1AC1331A),
    onSignal = Color(0xFFFFFFFF),
    scrim = Color(0x52101828),
    ivory = Color(0xFFFFF5D9),
    paperEdge = Color(0x00000000),
    glass = Color(0xCCFFFFFF),
    glassTop = Color(0xDBFFFFFF),
    glassBottom = Color(0xBDFFFFFF),
    glassBorder = Color(0x1410151F),
    glassHighlight = Color(0xF2FFFFFF),
    dockLensTop = Color(0x1F1F3B6E),
    dockLensBottom = Color(0x0F1F3B6E),
    dockLensBorder = Color(0x291F3B6E),
)

private val DarkPalette = LitePalette(
    dark = true,
    canvas = Color(0xFF0B0F16),
    card = Color(0xFF171C26),
    cardAlt = Color(0xFF212836),
    raised = Color(0xFF1A202B),
    wellStrong = Color(0xFF2C3444),
    primary = Color(0xFF8FB3FF),
    primaryPressed = Color(0xFF7AA2F5),
    primarySoft = Color(0xFF1C2942),
    onPrimary = Color(0xFF0A1630),
    accent = Color(0xFF8FB3FF),
    accentSoft = Color(0xFF1C2942),
    ink = Color(0xFFEEF1F6),
    ink2 = Color(0xFFB4BCCB),
    ink3 = Color(0xFF98A1B3),
    inkDisabled = Color(0xFF5B6475),
    line = Color(0x14FFFFFF),
    lineStrong = Color(0x24FFFFFF),
    ok = Color(0xFF5BD097),
    okSoft = Color(0xFF143025),
    amber = Color(0xFFF2B95A),
    amberFill = Color(0xFFF2B95A),
    amberSoft = Color(0xFF33270F),
    signal = Color(0xFFFF8A70),
    signalSoft = Color(0xFF36190F),
    signalGlow = Color(0x24FF8A70),
    onSignal = Color(0xFF2B0A03),
    scrim = Color(0x85000000),
    ivory = Color(0xFFFFF5D9),
    paperEdge = Color(0x0FFFFFFF),
    glass = Color(0xCC161B24),
    glassTop = Color(0xDB1E2430),
    glassBottom = Color(0xC212161E),
    glassBorder = Color(0x1AFFFFFF),
    glassHighlight = Color(0x24FFFFFF),
    dockLensTop = Color(0x388FB3FF),
    dockLensBottom = Color(0x198FB3FF),
    dockLensBorder = Color(0x428FB3FF),
)

val LocalLiteColors = staticCompositionLocalOf { LightPalette }

internal object LiteSize {
    val page = 16.dp
    val gap = 8.dp
    val section = 24.dp
    val card = 18.dp
    val hero = 22.dp
    val well = 12.dp
    val button = 14.dp
    val sheet = 28.dp
    val bar = 56.dp
    val dock = 64.dp
}

private val LiteTypography = Typography(
    displayMedium = TextStyle(fontSize = 40.sp, lineHeight = 44.sp, fontWeight = FontWeight.Bold, fontFeatureSettings = TabularNums, letterSpacing = (-0.5).sp),
    displaySmall = TextStyle(fontSize = 34.sp, lineHeight = 40.sp, fontWeight = FontWeight.Bold, fontFeatureSettings = TabularNums, letterSpacing = (-0.5).sp),
    headlineSmall = TextStyle(fontSize = 22.sp, lineHeight = 30.sp, fontWeight = FontWeight.Bold),
    titleLarge = TextStyle(fontSize = 20.sp, lineHeight = 26.sp, fontWeight = FontWeight.Bold),
    titleMedium = TextStyle(fontSize = 16.sp, lineHeight = 23.sp, fontWeight = FontWeight.SemiBold),
    titleSmall = TextStyle(fontSize = 15.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold),
    bodyLarge = TextStyle(fontSize = 15.sp, lineHeight = 24.sp, fontWeight = FontWeight.Normal),
    bodyMedium = TextStyle(fontSize = 13.5.sp, lineHeight = 20.sp, fontWeight = FontWeight.Normal),
    bodySmall = TextStyle(fontSize = 12.5.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium, fontFeatureSettings = TabularNums),
    labelMedium = TextStyle(fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold, fontFeatureSettings = TabularNums),
    labelSmall = TextStyle(fontSize = 11.5.sp, lineHeight = 14.sp, fontWeight = FontWeight.Medium, fontFeatureSettings = TabularNums),
)

@Composable
internal fun TronClassLiteTheme(
    themeMode: String,
    courseTones: CourseTones,
    content: @Composable () -> Unit,
) {
    val dark = when (themeMode) {
        "dark", "oled" -> true
        "light" -> false
        else -> isSystemInDarkTheme()
    }
    val palette = when {
        themeMode == "oled" -> DarkPalette.copy(canvas = Color.Black, card = Color(0xFF0E1219), raised = Color(0xFF141924))
        dark -> DarkPalette
        else -> LightPalette
    }
    val scheme = (if (dark) darkColorScheme() else lightColorScheme()).copy(
        primary = palette.primary, onPrimary = palette.onPrimary,
        primaryContainer = palette.primarySoft, onPrimaryContainer = palette.primary,
        secondary = palette.accent, onSecondary = palette.onPrimary,
        secondaryContainer = palette.primarySoft, onSecondaryContainer = palette.primary,
        background = palette.canvas, onBackground = palette.ink,
        surface = palette.card, onSurface = palette.ink,
        surfaceContainer = palette.raised, surfaceContainerHigh = palette.raised,
        surfaceContainerHighest = palette.cardAlt, surfaceTint = Color.Transparent,
        surfaceVariant = palette.cardAlt, onSurfaceVariant = palette.ink2,
        outline = palette.lineStrong, outlineVariant = palette.line,
        // The embedded timetable reads its alert colour from here, so both halves warn in the same red.
        tertiary = palette.signal, onTertiary = palette.onSignal,
        tertiaryContainer = palette.signalSoft, onTertiaryContainer = palette.signal,
        error = palette.amber, errorContainer = palette.amberSoft, scrim = palette.scrim,
    )

    CompositionLocalProvider(LocalLiteColors provides palette, LocalCourseTones provides courseTones) {
        MaterialTheme(
            colorScheme = scheme,
            typography = LiteTypography,
            shapes = Shapes(
                small = RoundedCornerShape(10.dp),
                medium = RoundedCornerShape(LiteSize.well),
                large = RoundedCornerShape(LiteSize.card),
                extraLarge = RoundedCornerShape(24.dp),
            ),
            content = content,
        )
    }
}
