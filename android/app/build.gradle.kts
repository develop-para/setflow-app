import java.util.Properties
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// Signing material lives outside version control (android/key.properties is
// gitignored). Without an upload key, local release builds use the debug key
// so `flutter run --release` still works in a fresh clone.
val keystoreProperties = Properties().apply {
    val keystoreFile = rootProject.file("key.properties")
    if (keystoreFile.exists()) {
        keystoreFile.inputStream().use { load(it) }
    }
}
val hasUploadKeystore = keystoreProperties.getProperty("storeFile") != null
// Play CI prepares a bundle for signing on the release workstation.
// Dart uppercases environment variable names on Windows.
val unsignedPlayBundle = providers.gradleProperty("SETFLOW_UNSIGNED_PLAY_BUNDLE").orNull == "true"

// Flutter와 네이티브가 같은 플래그를 읽는다. 일반/Play 빌드에는 설치 SDK를 넣지 않는다.
val appDistributionUpdates = (project.findProperty("dart-defines") as? String)
    ?.split(",")
    ?.any { String(Base64.getDecoder().decode(it)) == "APP_DISTRIBUTION_UPDATES=true" }
    ?: false

android {
    buildFeatures { buildConfig = true }
    testOptions { unitTests.isIncludeAndroidResources = true }
    namespace = "com.teampara.setflow"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        buildConfigField("boolean", "APP_DISTRIBUTION_UPDATES", appDistributionUpdates.toString())
        applicationId = "com.teampara.setflow"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasUploadKeystore) {
            create("upload") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                unsignedPlayBundle -> null
                hasUploadKeystore -> signingConfigs.getByName("upload")
                else -> signingConfigs.getByName("debug")
            }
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

// Host Android tests package the merged assets too. Flutter writes into that
// directory in a separate task, so AGP 9 needs this dependency stated explicitly.
tasks.configureEach {
    if (name.startsWith("package") && name.endsWith("UnitTestForUnitTest")) {
        val variant = name.removePrefix("package").removeSuffix("UnitTestForUnitTest")
        dependsOn("copyFlutterAssets$variant")
    }
}

dependencies {
    // Bundled Korean OCR works immediately without a model download or cloud upload.
    implementation("com.google.mlkit:text-recognition-korean:16.0.1")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.16.1")
    implementation("com.google.firebase:firebase-appdistribution-api:16.0.0-beta20")
    if (appDistributionUpdates) {
        implementation("com.google.firebase:firebase-appdistribution:16.0.0-beta20")
    }
}
