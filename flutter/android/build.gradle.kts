plugins { id("com.android.library") }

android {
    namespace = "dev.swift_host"
    compileSdk = 36
    defaultConfig { minSdk = 28 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

androidComponents {
    onVariants { variant ->
        // Flutter can create a debuggable profile variant. Only debug compiles the override loader.
        if (variant.buildType != "debug") {
            variant.sources.java?.addStaticSourceDirectory("src/packaged/java")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("com.google.zxing:core:3.5.3")
}
