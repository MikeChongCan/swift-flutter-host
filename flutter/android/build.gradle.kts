import java.net.URI
import java.util.Properties
import java.util.zip.CRC32
import java.security.MessageDigest

plugins { id("com.android.library") }

// A native application already owns backup policy, startup and entry points.
val screenOnly = providers.gradleProperty("swiftHostScreenOnly").orNull == "true"
android {
    namespace = "dev.swift_host"
    compileSdk = 36
    defaultConfig {
        minSdk = 28
        if (screenOnly) consumerProguardFiles("screen.pro")
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

androidComponents {
    // The generated Flutter module can expose the legacy Gradle accessor,
    // whose source set type is different from the AGP 9 implementation.
    if (screenOnly) finalizeDsl { library ->
        val main = library.sourceSets.getByName("main")
        main.manifest.srcFile("src/screen/AndroidManifest.xml")
        main.kotlin.directories.add("src/screen/kotlin")
    }
    onVariants { variant ->
        // Flutter can create a debuggable profile variant. Only debug compiles the override loader.
        if (variant.buildType != "debug") {
            variant.sources.java?.addStaticSourceDirectory("src/packaged/java")
        }
    }
}

// Reject a partial or mixed set before packaging the plugin or the AAR.
val verifyTimeZones = tasks.register("verifyTimeZones") {
    val rules = layout.projectDirectory.dir("src/main/assets/swift-host-tz")
    inputs.dir(rules)
    doLast {
        val pin = Properties()
        rules.file("pin.properties").asFile.inputStream().use { pin.load(it) }
        for (name in listOf("zoneinfo64.res", "windowsZones.res", "timezoneTypes.res", "metaZones.res", "LICENSE.txt")) {
            val bytes = rules.file(name).asFile.readBytes()
            val hash = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
            check(hash == pin.getProperty(name)) { "Timezone data failed verification: $name" }
            if (name.endsWith(".res")) {
                val crc = CRC32().apply { update(bytes) }.value.toString()
                check(crc == pin.getProperty("crc32.$name")) { "Timezone cache checksum mismatch: $name" }
            }
        }
    }
}
tasks.named("preBuild").configure { dependsOn(verifyTimeZones) }

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("com.google.zxing:core:3.5.3")
}

// WorkManager adds boot receivers, a startup provider and permissions to the
// final APK. A screen uses the native app's background policy. For existing
// Flutter projects only the literal "false" opts out of transfers.
val transfers = !screenOnly && providers.gradleProperty("swiftHostBackgroundTransfers").orNull != "false"
val scheduledTasks = !screenOnly && (providers.gradleProperty("swiftHostBackgroundTasks").orNull?.toBoolean() ?: transfers)
if (transfers || scheduledTasks) {
    dependencies {
        implementation("androidx.work:work-runtime:2.10.5")
        if (scheduledTasks) implementation("androidx.concurrent:concurrent-futures:1.1.0")
    }
    android.defaultConfig.consumerProguardFiles("workmanager.pro")
    androidComponents.onVariants { variant ->
        if (transfers) variant.sources.java?.addStaticSourceDirectory("src/transfers/java")
        if (scheduledTasks) variant.sources.java?.addStaticSourceDirectory("src/tasks/java")
    }
}

if (providers.gradleProperty("swiftHostOCR").orNull == "true") {
    rootProject.allprojects {
        repositories.maven {
            url = uri("https://jitpack.io")
            content { includeGroup("cz.adaptech.tesseract4android") }
        }
    }
    dependencies { implementation("cz.adaptech.tesseract4android:tesseract4android:4.9.0") }
    val assets = layout.buildDirectory.dir("generated/ocrAssets")
    val revision = "87416418657359cb625c412a48b6e1d6d41c29bd"
    val models = mapOf(
        "eng" to "7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2",
        "fra" to "ced037562e8c80c13122dece28dd477d399af80911a28791a66a63ac1e3445ca",
        "chi_sim" to "a5fcb6f0db1e1d6d8522f39db4e848f05984669172e584e8d76b6b3141e1f730",
    )
    val prepareOCR = tasks.register("prepareOCR") {
        inputs.property("models", models)
        outputs.dir(assets)
        doLast {
            val dir = assets.get().dir("tessdata").asFile
            dir.mkdirs()
            models.forEach { (name, digest) ->
                val target = dir.resolve("$name.traineddata")
                val bytes = URI("https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/$revision/${target.name}").toURL().readBytes()
                val hash = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
                check(hash == digest) { "Unexpected checksum for ${target.name}" }
                target.writeBytes(bytes)
            }
        }
    }
    android.defaultConfig.consumerProguardFiles("ocr.pro")
    androidComponents.onVariants { variant ->
        variant.sources.java?.addStaticSourceDirectory("src/ocr/java")
        variant.sources.assets?.addStaticSourceDirectory(assets.get().asFile.absolutePath)
    }
    tasks.named("preBuild").configure { dependsOn(prepareOCR) }
}
