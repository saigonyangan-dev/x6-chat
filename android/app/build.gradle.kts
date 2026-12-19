import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android Gradle plugin.
    id("dev.flutter.flutter-gradle-plugin")
}

// X6 Chat build switch, same as the Dart side's X6_BUILD: first the
// --dart-define the flutter tool hands Gradle (project property
// "dart-defines", comma-separated base64 of KEY=value), then the X6_BUILD
// environment variable, default true. X6_BUILD=false builds upstream Kelivo.
val x6Build: Boolean = run {
    val fromDefines = (project.findProperty("dart-defines") as String?)
        ?.split(",")
        ?.mapNotNull { encoded ->
            try {
                String(Base64.getDecoder().decode(encoded.trim()), Charsets.UTF_8)
            } catch (_: IllegalArgumentException) {
                null
            }
        }
        ?.lastOrNull { it.startsWith("X6_BUILD=") }
        ?.substringAfter("=")
    (fromDefines ?: System.getenv("X6_BUILD") ?: "true").trim() != "false"
}

android {
    namespace = "com.psyche.kelivo"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        // X6 Chat: own application id (Kotlin namespace stays com.psyche.kelivo
        // to keep upstream merges small); X6_BUILD=false gives back Kelivo's.
        applicationId = if (x6Build) "ai.x6.chat" else "com.psyche.kelivo"
        manifestPlaceholders["appLabel"] = if (x6Build) "X6 Chat" else "Kelivo"
        // OAuth completion callback scheme: X6 Chat must not claim Kelivo's
        // psyche.kelivo:// (both apps can be installed side by side).
        val oauthScheme = if (x6Build) "ai.x6.chat" else "psyche.kelivo"
        manifestPlaceholders["oauthScheme"] = oauthScheme
        buildConfigField("String", "OAUTH_CALLBACK_SCHEME", "\"$oauthScheme\"")
        buildConfigField("String", "APP_DISPLAY_NAME", if (x6Build) "\"X6 Chat\"" else "\"Kelivo\"")
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Flutter controls APK ABI filtering, including --split-per-abi.
        externalNativeBuild {
            cmake {
                abiFilters += listOf("armeabi-v7a", "arm64-v8a", "x86_64")
            }
        }
        // X6 Chat ships arm64 only: the prebuilt proot libraries under
        // jniLibs/{armeabi-v7a,x86_64} would otherwise land in the APK.
        if (x6Build) {
            ndk {
                abiFilters.clear()
                abiFilters += listOf("arm64-v8a")
            }
        }
    }

    buildFeatures {
        buildConfig = true
    }

    // X6 Chat resource overrides (shortcuts.xml with its own targetPackage).
    if (x6Build) {
        sourceSets {
            for (type in listOf("debug", "release", "profile")) {
                maybeCreate(type).res.srcDir("src/x6/res")
            }
            // Drops PhoneControlService (accessibility): Play Protect blocks
            // sideloaded APKs that declare BIND_ACCESSIBILITY_SERVICE.
            maybeCreate("release").manifest.srcFile("src/x6/AndroidManifest.xml")
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
        unitTests.isIncludeAndroidResources = true
    }

    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(keystorePropertiesFile.inputStream())
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        getByName("release") {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11
    }
}

flutter {
    source = "../.."
}

val requiredProotLibs = listOf(
    "armeabi-v7a/libproot_exec.so",
    "armeabi-v7a/libproot_loader.so",
    "armeabi-v7a/libtalloc.so",
    "armeabi-v7a/libandroid-shmem.so",
    "arm64-v8a/libproot_exec.so",
    "arm64-v8a/libproot_loader.so",
    "arm64-v8a/libtalloc.so",
    "arm64-v8a/libandroid-shmem.so",
    "x86_64/libproot_exec.so",
    "x86_64/libproot_loader.so",
    "x86_64/libtalloc.so",
    "x86_64/libandroid-shmem.so",
)

tasks.register<Exec>("fetchProot") {
    val repoRoot = rootProject.projectDir.parentFile
    commandLine("bash", repoRoot.resolve("tool/fetch_proot.sh").absolutePath)
    workingDir = repoRoot
    onlyIf {
        val jniLibs = layout.projectDirectory.dir("src/main/jniLibs")
        requiredProotLibs.any { name ->
            val so = jniLibs.file(name).asFile
            !so.isFile || so.length() == 0L
        }
    }
}

tasks.whenTaskAdded {
    if (name == "preBuild") {
        dependsOn("fetchProot")
    }
}
tasks.findByName("preBuild")?.dependsOn("fetchProot")

dependencies {
    implementation("androidx.browser:browser:1.9.0")
    implementation("org.tukaani:xz:1.10")
    // Required for core library desugaring (used by flutter_local_notifications)
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.16.1")
}
