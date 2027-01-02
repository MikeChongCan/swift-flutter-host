import groovy.json.JsonSlurper
import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val versions = Properties().apply {
    rootDir.resolve("../../framework/tools/versions.env").takeIf { it.isFile }?.inputStream()?.use { load(it) }
}

val archive = rootDir.resolve("../../framework/manifest.json").takeIf { it.isFile }
val archiveTarget = archive?.let { (JsonSlurper().parse(it) as Map<*, *>)["target"] }
val archiveAbi = when (archiveTarget) {
    "android-x86_64" -> "x86_64"
    "android-armv7" -> "armeabi-v7a"
    else -> "arm64-v8a"
}
val swiftHostAbi = providers.gradleProperty("swiftHostAbi").orElse(archiveAbi)

android {
    namespace = "dev.swifthost.examples.fieldnotes"
    compileSdk = flutter.compileSdkVersion
    // Older releases shipped the NDK version separately.
    ndkVersion = versions.getProperty("NDK_VERSION") ?: rootDir.resolve("../../framework/tools/android-ndk-version").readText().trim()

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Keep transitive native dependencies on the Swift library ABI.
        if (providers.gradleProperty("split-per-abi").orNull != "true") {
            ndk {
                abiFilters.clear()
                abiFilters.add(swiftHostAbi.get())
            }
        }
        applicationId = "dev.swifthost.examples.fieldnotes"
        val defines = providers.gradleProperty("dart-defines").orNull.orEmpty()
        if (defines.split(",").any { String(Base64.getDecoder().decode(it)) == "FIELDNOTES_DEMO=1" }) {
            applicationIdSuffix = ".demo"
        }
        minSdk = 28 // the Swift library is built for Android 9
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
