import java.util.Properties
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val versions = Properties().apply {
    rootDir.resolve("../../framework/tools/versions.env").takeIf { it.isFile }?.inputStream()?.use { load(it) }
}

val keystorePath = System.getenv("EXAMPLES_KEYSTORE_PATH")
val keystorePassword = System.getenv("EXAMPLES_KEYSTORE_PASSWORD")
require((keystorePath == null) == (keystorePassword == null)) {
    "Set both EXAMPLES_KEYSTORE_PATH and EXAMPLES_KEYSTORE_PASSWORD, or neither."
}
require(keystorePath == null || (!keystorePath.isNullOrBlank() && !keystorePassword.isNullOrEmpty())) {
    "EXAMPLES_KEYSTORE_PATH and EXAMPLES_KEYSTORE_PASSWORD must not be empty."
}

val swiftHostAbi = providers.gradleProperty("swiftHostAbi").orElse("arm64-v8a")

android {
    namespace = "dev.swifthost.examples.todo"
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
        applicationId = "dev.swifthost.examples.todo"
        val defines = providers.gradleProperty("dart-defines").orNull.orEmpty()
        if (defines.split(",").any { String(Base64.getDecoder().decode(it)) == "TODO_DEMO=1" }) {
            applicationIdSuffix = ".demo"
        }
        minSdk = 28 // the Swift library is built for Android 9
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        keystorePath?.let { path ->
            create("examples") {
                storeFile = file(path)
                storeType = "PKCS12"
                storePassword = keystorePassword
                keyAlias = "examples"
                keyPassword = keystorePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (keystorePath == null) "debug" else "examples")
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
