import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // O plugin do Flutter deve vir depois dos plugins Android e Kotlin.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()

if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use(keystoreProperties::load)
}

android {
    namespace = "com.insiders.riderx"
    compileSdk = 36
    ndkVersion = providers.gradleProperty("riderx.ndkVersion").get()

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        multiDexEnabled = true
        applicationId = "com.insiders.riderx"

        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    testImplementation("junit:junit:4.13.2")

    // O acompanhamento do cliente usa a mesma base visual nativa do motorista:
    // LocationPuck2D oficial, NavigationLocationProvider e MapView Android.
    implementation("com.mapbox.navigationcore:android-ndk27:3.27.0")
    implementation("com.mapbox.navigationcore:ui-maps-ndk27:3.27.0")
    implementation("com.mapbox.navigationcore:ui-components-ndk27:3.27.0")

    implementation("androidx.appcompat:appcompat:1.7.1")
    implementation("androidx.core:core-ktx:1.16.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.9.1")
    implementation("com.google.android.material:material:1.12.0")
}





// Impede publicar acidentalmente um APK release sem a chave oficial.
tasks.configureEach {
    if (name.contains("Release", ignoreCase = true)) {
        doFirst {
            if (!hasReleaseKeystore) {
                throw GradleException(
                    "Assinatura release ausente. Copie key.properties.example para key.properties " +
                        "e configure o keystore de produção."
                )
            }
        }
    }
}
