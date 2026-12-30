import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val versions = Properties().apply {
    rootDir.resolve("../../../../cli/versions.env").inputStream().use { load(it) }
}

val swiftHostAbi = providers.gradleProperty("swiftHostAbi").orElse("arm64-v8a")

android {
    namespace = "dev.gate.gate0"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = versions.getProperty("NDK_VERSION")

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
        applicationId = "dev.gate.gate0"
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
