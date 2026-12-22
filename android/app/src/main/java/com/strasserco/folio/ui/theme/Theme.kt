package com.strasserco.folio.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

object FolioColors {
    val Amber = Color(0xFFEAA53C)
    val AmberDark = Color(0xFFA5641A)
    val LightBackground = Color(0xFFF5F1E9)
    val LightCard = Color(0xFFFFFDF8)
    val LightInk = Color(0xFF24211C)
    val LightMuted = Color(0xFF6B6358)

    val DarkBackground = Color(0xFF0E0F11)
    val DarkCard = Color(0xFF1B1C21)
    val DarkInk = Color(0xFFEDE8DF)
    val DarkMuted = Color(0xFF9C968D)
}

private val LightColors = lightColorScheme(
    primary = FolioColors.AmberDark,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFF8E6C8),
    onPrimaryContainer = Color(0xFF3A2004),
    secondary = FolioColors.Amber,
    onSecondary = Color(0xFF241604),
    background = FolioColors.LightBackground,
    onBackground = FolioColors.LightInk,
    surface = FolioColors.LightCard,
    onSurface = FolioColors.LightInk,
    surfaceVariant = Color(0xFFEBE4D8),
    onSurfaceVariant = FolioColors.LightMuted,
    outline = Color(0x1F24211C),
)

private val DarkColors = darkColorScheme(
    primary = FolioColors.Amber,
    onPrimary = Color(0xFF1F1303),
    primaryContainer = Color(0xFF3E2A0B),
    onPrimaryContainer = Color(0xFFFCE3B9),
    secondary = FolioColors.Amber,
    onSecondary = Color(0xFF1F1303),
    background = FolioColors.DarkBackground,
    onBackground = FolioColors.DarkInk,
    surface = FolioColors.DarkCard,
    onSurface = FolioColors.DarkInk,
    surfaceVariant = Color(0xFF262830),
    onSurfaceVariant = FolioColors.DarkMuted,
    outline = Color(0x22EDE8DF),
)

private val FolioTypography = Typography(
    headlineLarge = TextStyle(
        fontFamily = FontFamily.Serif,
        fontWeight = FontWeight.SemiBold,
        fontSize = 30.sp,
        lineHeight = 36.sp,
    ),
    headlineMedium = TextStyle(
        fontFamily = FontFamily.Serif,
        fontWeight = FontWeight.SemiBold,
        fontSize = 24.sp,
        lineHeight = 30.sp,
    ),
    titleLarge = TextStyle(
        fontFamily = FontFamily.Serif,
        fontWeight = FontWeight.SemiBold,
        fontSize = 20.sp,
        lineHeight = 26.sp,
    ),
    titleMedium = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.SemiBold,
        fontSize = 16.sp,
        lineHeight = 22.sp,
    ),
    bodyLarge = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.Normal,
        fontSize = 15.sp,
        lineHeight = 22.sp,
    ),
    bodyMedium = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.Normal,
        fontSize = 14.sp,
        lineHeight = 20.sp,
    ),
    labelMedium = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.Medium,
        fontSize = 12.sp,
        lineHeight = 16.sp,
    ),
)

@Composable
fun FolioTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    MaterialTheme(
        colorScheme = if (darkTheme) DarkColors else LightColors,
        typography = FolioTypography,
        content = content,
    )
}
