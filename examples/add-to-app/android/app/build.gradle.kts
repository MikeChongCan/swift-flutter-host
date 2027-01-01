plugins { id("com.android.application") }
apply(plugin = "org.jetbrains.kotlin.plugin.compose")
apply(plugin = "org.jetbrains.kotlin.plugin.serialization")

android {
    namespace = "dev.swift_host.trails"
    compileSdk { version = release(37) { minorApiLevel = 2 } }

    defaultConfig {
        applicationId = "dev.swift_host.trails"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
        ndk { abiFilters += "arm64-v8a" }
    }
    buildFeatures { compose = true; buildConfig = true }
    testOptions.unitTests.isIncludeAndroidResources = true
    flavorDimensions += "screen"
    productFlavors {
        create("nativeOnly") { dimension = "screen" }
        create("embedded") { dimension = "screen" }
    }
    // tools/android-swift writes into main. Only the embedded flavor may package its output.
    sourceSets["main"].jniLibs.directories.clear()
    sourceSets["main"].assets.directories.clear()
    sourceSets["embedded"].jniLibs.directories.add("src/main/jniLibs")
    sourceSets["embedded"].assets.directories.add("src/main/assets")
    buildTypes {
        create("trial") {
            initWith(getByName("release"))
            matchingFallbacks += "release"
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2026.09.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.9.0")
    add("embeddedImplementation", "dev.swift_host.screen:flutter_release:1.0")
    testImplementation("junit:junit:4.13.2")
    add("testEmbeddedImplementation", "org.robolectric:robolectric:4.17")
    add("testEmbeddedImplementation", "androidx.compose.ui:ui-test-junit4")
}
