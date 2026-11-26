import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

/*
 * Release signing, when this machine has the key.
 *
 * The same properties file the Capacitor build reads (local/keystore/release.properties
 * at the repository root, git-ignored with the keystore it points at). Play
 * identifies the app by this key, so the Flutter build that replaces the
 * Capacitor app in place must be signed with it. Absent on a fresh clone: the
 * release variant then builds unsigned, which Android refuses to install.
 */
val releasePropsFile = rootProject.file("../../../local/keystore/release.properties")
val releaseProps = Properties().apply {
    if (releasePropsFile.exists()) releasePropsFile.inputStream().use { load(it) }
}

val devApplicationId = providers.gradleProperty("meetifyy.devApplicationId").get()
val devAppLabel = providers.gradleProperty("meetifyy.devAppLabel").get()

android {
    namespace = "app.meetifyy"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        // AGP 9 disables resValue by default; the flavours use it for app_name.
        resValues = true
    }

    defaultConfig {
        applicationId = "app.meetifyy"
        // Ties a crash's Java/Kotlin frames to the R8 mapping uploaded with this
        // build: tool/release/build_release.sh passes a fresh UUID and uploads
        // the mapping under it; Sentry reads it from the manifest. Empty
        // (nothing to match) in builds that upload no mapping.
        manifestPlaceholders["sentryProguardUuid"] =
            (project.findProperty("meetifyy.proguardUuid") as String?) ?: ""
        // Same floor and target as the Capacitor app (the session vault's
        // Keystore AES-GCM key needs API 23).
        minSdk = 24
        targetSdk = 36
        // From pubspec.yaml (version: name+code).
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (releasePropsFile.exists()) {
                storeFile = file(releaseProps.getProperty("storeFile"))
                storePassword = releaseProps.getProperty("storePassword")
                keyAlias = releaseProps.getProperty("keyAlias")
                keyPassword = releaseProps.getProperty("keyPassword")
            }
        }
    }

    /*
     * Environment flavours. Each pairs with a Dart config file
     * (app/config/<flavour>.json, passed with --dart-define-from-file) that
     * names its API, and with its own google-services.json under src/<flavour>/.
     *
     *  dev       development API; its own application id while the Capacitor
     *            DEV APP is installed beside it; debug key even for release-mode
     *            builds (used for profiling, never shipped).
     *  playtest  Play closed testing: release-signed app.meetifyy talking to the
     *            development API, as the Capacitor playtest build does.
     *  prod      the store app.
     *
     * appLinkHost is the host whose App Links this build claims. A development
     * build must never answer production links (they would open real users'
     * content against the development backend).
     */
    flavorDimensions += "env"
    productFlavors {
        create("dev") {
            dimension = "env"
            applicationId = devApplicationId
            resValue("string", "app_name", devAppLabel)
            manifestPlaceholders["appLinkHost"] = "dev.meetifyy.app"
            signingConfig = signingConfigs.getByName("debug")
        }
        create("playtest") {
            dimension = "env"
            applicationId = "app.meetifyy"
            resValue("string", "app_name", "Meetifyy")
            manifestPlaceholders["appLinkHost"] = "meetifyy.app"
            if (releasePropsFile.exists()) signingConfig = signingConfigs.getByName("release")
        }
        create("prod") {
            dimension = "env"
            applicationId = "app.meetifyy"
            resValue("string", "app_name", "Meetifyy")
            manifestPlaceholders["appLinkHost"] = "meetifyy.app"
            if (releasePropsFile.exists()) signingConfig = signingConfigs.getByName("release")
        }
    }

    buildTypes {
        release {
            // R8 (P12): shrinks, optimises and obfuscates the Java/Kotlin side.
            // The Dart side is obfuscated by the build command
            // (tool/release/build_release.sh: --obfuscate --split-debug-info).
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.core:core-splashscreen:1.2.0")
    implementation("com.google.firebase:firebase-messaging:25.0.1")
}

val googleServicesFiles = listOf(
    "src/dev/google-services.json",
    "src/playtest/google-services.json",
    "src/prod/google-services.json",
).map { file(it) }.filter { it.exists() && it.readText().isNotBlank() }

if (googleServicesFiles.isNotEmpty()) {
    apply(plugin = "com.google.gms.google-services")
    extensions.findByName("googleServices")?.let { ext ->
        val enumClass = ext.javaClass.getMethod("getMissingGoogleServicesStrategy").returnType
        val warn = enumClass.getField("WARN").get(null)
        ext.javaClass.getMethod("setMissingGoogleServicesStrategy", enumClass).invoke(ext, warn)
    }
}

/*
 * A release that people install must have push (D-100). The plugin above is
 * applied only when a Firebase file exists, with missing files downgraded to a
 * warning, so a playtest or prod release built without its file would build
 * fine and ship with push silently off. Those releases now stop instead, unless
 * the build says so on purpose: -PallowNoPush=true (a local smoke build).
 */
val allowNoPush = providers.gradleProperty("allowNoPush").map { it == "true" }.getOrElse(false)
for (flavor in listOf("playtest", "prod")) {
    val variant = flavor.replaceFirstChar { it.uppercase() } + "Release"
    val firebaseFile = file("src/$flavor/google-services.json")
    val check = tasks.register("checkPushConfig$variant") {
        group = "verification"
        description = "Fails the $flavor release when its google-services.json is missing."
        doLast {
            if (!allowNoPush && (!firebaseFile.exists() || firebaseFile.readText().isBlank())) {
                throw GradleException(
                    "The $flavor release has no src/$flavor/google-services.json, so it would ship " +
                        "without push notifications. Add the file (owner-held, git-ignored), or pass " +
                        "-PallowNoPush=true for a build that is never released.",
                )
            }
        }
    }
    tasks.matching { it.name == "pre${variant}Build" }.configureEach { dependsOn(check) }
}

flutter {
    source = "../.."
}
