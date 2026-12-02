plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.android.multiplatform) apply false
    alias(libs.plugins.kotlin.multiplatform) apply false
    alias(libs.plugins.kotlin.serialization) apply false
    alias(libs.plugins.kotlin.compose) apply false
    alias(libs.plugins.ksp) apply false
    alias(libs.plugins.room3) apply false
    alias(libs.plugins.hilt) apply false
}

subprojects {
    dependencyLocking { lockAllConfigurations() }
}
