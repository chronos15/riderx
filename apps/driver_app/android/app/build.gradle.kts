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


// Hotfix 10.40.3: ao extrair um patch sobre versões antigas, arquivos Kotlin
// removidos do ZIP podem continuar no disco e declarar novamente MainActivity.
// A limpeza acontece durante a configuração do módulo, antes de o AGP montar
// a lista de fontes. Evita depender de APIs de exclusão incompatíveis com o
// AndroidSourceDirectorySet do Kotlin DSL.
val legacyDriverActivityDirectories = listOf(
    file("src/main/kotlin/com/example/uber_driver_app"),
    file("src/main/kotlin/io/ridex/uber_driver_app"),
    file("src/main/kotlin/com/insiders/ridexdriver"),
)

legacyDriverActivityDirectories.forEach { legacyDirectory ->
    if (legacyDirectory.exists() && !legacyDirectory.deleteRecursively()) {
        throw GradleException(
            "Não foi possível remover a Activity Android legada: ${legacyDirectory.absolutePath}"
        )
    }
}

android {
    namespace = "com.insiders.riderxdriver"
    compileSdk = 36
    ndkVersion = providers.gradleProperty("riderx.ndkVersion").get()

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        multiDexEnabled = true
        applicationId = "com.insiders.riderxdriver"

        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildFeatures {
        viewBinding = true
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

    // Hotfix 10.40.4: o serviço Kotlin nativo de chamadas usa RemoteMessage
    // diretamente. A dependência Flutter não expõe, por contrato, as classes
    // do SDK Firebase ao código-fonte do módulo app. O BoM mantém as versões
    // nativas alinhadas e o módulo principal substitui os antigos artefatos KTX.
    implementation(platform("com.google.firebase:firebase-bom:34.16.0"))
    implementation("com.google.firebase:firebase-messaging")

    // Mapbox Navigation SDK nativo para Android. A família NDK 27 inclui
    // compatibilidade com páginas de memória de 16 KB.
    implementation("com.mapbox.navigationcore:android-ndk27:3.27.0")
    implementation("com.mapbox.navigationcore:ui-maps-ndk27:3.27.0")
    implementation("com.mapbox.navigationcore:voice-ndk27:3.27.0")
    implementation("com.mapbox.navigationcore:tripdata-ndk27:3.27.0")
    implementation("com.mapbox.navigationcore:ui-components-ndk27:3.27.0")

    implementation("androidx.appcompat:appcompat:1.7.1")
    implementation("androidx.constraintlayout:constraintlayout:2.2.1")
    implementation("androidx.cardview:cardview:1.0.0")
    implementation("androidx.core:core-ktx:1.16.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.9.1")
    implementation("com.google.android.material:material:1.12.0")

    // Permite ao Navigation SDK usar o Fused Location Provider do Google
    // quando Google Play Services estiver disponível no aparelho.
    implementation("com.google.android.gms:play-services-location:21.0.1")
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

