plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.example.customer"
    // flutter_local_notifications and androidx.core 1.19 need compileSdk 37 (compile-time only; targetSdk is unchanged).
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications needs Java 8+ library APIs on older Android versions.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "in.speedmoney.customer"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Phone Number Hint (Google Identity Services) + Google account chooser: see IdentityHints.kt.
    implementation("com.google.android.gms:play-services-auth:21.3.0")
}

// Never ship a secret inside the app: the app's .env is bundled as a Flutter asset, so anyone can read it from the APK.
// Release builds fail if it holds a secret-looking key with a value; debug builds only warn. (Secrets live on the server.)
val secretLikeKey = Regex("(SECRET|PRIVATE|PASSWORD|AUTH_TOKEN|SERVICE_ACCOUNT)", RegexOption.IGNORE_CASE)
val envLine = Regex("""^\s*([A-Za-z0-9_]+)\s*=\s*(.*)$""")
tasks.matching { it.name.startsWith("pre") && it.name.endsWith("Build") }.configureEach {
    doFirst {
        val env = rootProject.file("../.env")
        if (!env.exists()) return@doFirst
        val leaks = env.readLines().mapNotNull { envLine.find(it) }
            .filter { secretLikeKey.containsMatchIn(it.groupValues[1]) && it.groupValues[2].trim().trim('"', '\'').isNotEmpty() }
            .map { it.groupValues[1] }
        if (leaks.isEmpty()) return@doFirst
        val msg = "The app's .env would bundle secrets into the APK: ${leaks.joinToString()}. Remove them from .env (the server keeps secrets)."
        if (name.contains("Release", ignoreCase = true)) throw GradleException(msg) else logger.warn("WARNING: $msg")
    }
}
