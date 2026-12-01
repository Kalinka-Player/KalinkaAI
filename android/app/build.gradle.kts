import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Release keystore credentials live in android/key.properties (gitignored).
// See android/key.properties.example for the expected format.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

// Flutter publishes an app bundle to Play and a separate universal APK to
// GitHub/IzzyOnDroid. Keep the Play SDK out of the independent distribution.
val playDistribution = providers.gradleProperty("kalinkaPlay").orNull?.toBooleanStrict()
    ?: gradle.startParameter.taskNames.any { it.substringAfterLast(':') == "bundleRelease" }

android {
    sourceSets.getByName("main").kotlin.srcDir(
        if (playDistribution) "src/play/kotlin" else "src/standalone/kotlin"
    )
    namespace = "org.kalinka.kalinka"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    defaultConfig {
        applicationId = "org.kalinka.kalinka"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "Kalinka"
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    dependenciesInfo {
        // No Google-encrypted dependency metadata in the APK/AAB —
        // it is unreadable by anyone but Google Play and gets flagged
        // by F-Droid/IzzyOnDroid scanners.
        includeInApk = false
        includeInBundle = false
    }

    buildTypes {
        // Debug and profile are signed with the debug key, so under the release
        // ID they could only replace the release install, wiping its settings.
        // Flutter's plugin copies profile from debug before this block runs,
        // so profile is set here too; it shares the debug install.
        for (name in listOf("debug", "profile")) {
            getByName(name) {
                applicationIdSuffix = ".debug"
                versionNameSuffix = "-$name"
                manifestPlaceholders["appLabel"] = "Kalinka Debug"
            }
        }
        release {
            // Falls back to debug keys when key.properties is absent,
            // so `flutter run --release` still works on dev machines.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            // Robolectric's Conscrypt provider loads JNI in the test JVM.
            it.jvmArgs("--enable-native-access=ALL-UNNAMED")
        }
    }
}

// Kotlin 2.4 removed the kotlinOptions DSL; this is its replacement, and it
// has to match compileOptions above.
kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_11
    }
}

flutter {
    source = "../.."
}

// Flutter 3.47 doesn't wire asset generation into AGP 9's unit-test APKs.
tasks.matching {
    it.name.startsWith("package") && it.name.endsWith("UnitTestForUnitTest")
}.configureEach {
    val variant = name.removePrefix("package").removeSuffix("UnitTestForUnitTest")
    dependsOn("copyFlutterAssets$variant")
}

dependencies {
    if (playDistribution) implementation("com.google.android.play:app-update:2.1.0")
    implementation("androidx.media:media:1.7.0")
    implementation("androidx.mediarouter:mediarouter:1.8.1")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("androidx.mediarouter:mediarouter-testing:1.8.1")
    testImplementation("org.robolectric:robolectric:4.16.1")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
}
