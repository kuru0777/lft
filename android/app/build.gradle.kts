import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Yayın anahtarı depoda durmaz. Yoksa APK yine derlenir ama yayınlanmışın üzerine kurulamaz.
val signing = rootProject.file("key.properties").takeIf { it.exists() }
    ?.let { file -> Properties().apply { file.inputStream().use(::load) } }

android {
    namespace = "app.lft"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.lft"
        minSdk = flutter.minSdkVersion
        // Flutter güncellenince kendiliğinden artmasın: 37'den itibaren yerel ağa erişmek için
        // kullanıcıdan ayrıca izin istemek gerekir.
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signing?.let {
        signingConfigs.create("release") {
            storeFile = file(it.getProperty("storeFile"))
            storePassword = it.getProperty("storePassword")
            keyAlias = it.getProperty("keyAlias")
            keyPassword = it.getProperty("keyPassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (signing != null) "release" else "debug")
        }
    }
}

// LFT yalnızca arm64 için derlenir. Eklentilerden gelen diğer kitaplıklar kalırsa Android onu eski
// ARM telefonlara da kurar, LFT orada açılmaz. Öykünücüde çalışan hata ayıklama sürümüne dokunulmaz.
androidComponents {
    onVariants(selector().withBuildType("release")) {
        it.packaging.jniLibs.excludes.addAll("lib/armeabi-v7a/**", "lib/x86_64/**")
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
