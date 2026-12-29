import java.io.FileInputStream
import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropsFile = rootProject.file("key.properties")
val keystoreProps = Properties()
val hasKeystoreProps = keystorePropsFile.exists()
if (hasKeystoreProps) {
    FileInputStream(keystorePropsFile).use { keystoreProps.load(it) }
    val requiredKeys = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    val missing = requiredKeys.filter { keystoreProps.getProperty(it).isNullOrBlank() }
    if (missing.isNotEmpty()) {
        throw GradleException("Missing required keys in key.properties: ${missing.joinToString(", ")}")
    }
    val resolvedStore = rootProject.file(keystoreProps.getProperty("storeFile"))
    if (!resolvedStore.exists()) {
        throw GradleException("Release keystore file not found: ${resolvedStore.absolutePath}")
    }
} else if (System.getenv("CI") == "true" || System.getenv("KUNNASH_REQUIRE_RELEASE_SIGNING") == "1") {
    throw GradleException("Release signing key.properties is required")
} else {
    logger.warn("Using debug signing for release build (key.properties not found)")
}

android {
    namespace = "com.kunnash.kunnash_blood"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kunnash.kunnash_blood"
        minSdk = maxOf(flutter.minSdkVersion, 28)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasKeystoreProps) {
            create("release") {
                storeFile = rootProject.file(keystoreProps.getProperty("storeFile"))
                storePassword = keystoreProps.getProperty("storePassword")
                keyAlias = keystoreProps.getProperty("keyAlias")
                keyPassword = keystoreProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasKeystoreProps) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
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
