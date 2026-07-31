import org.gradle.api.initialization.resolve.RepositoriesMode
import org.gradle.authentication.http.BasicAuthentication

pluginManagement {
    val flutterSdkPath = run {
        val properties = java.util.Properties()

        file("local.properties").inputStream().use {
            properties.load(it)
        }

        val flutterSdkPath = properties.getProperty("flutter.sdk")

        require(flutterSdkPath != null) {
            "flutter.sdk not set in local.properties"
        }

        flutterSdkPath
    }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    // Centraliza a resolução para garantir que Flutter e Mapbox usem os
    // repositórios autenticados/declarados abaixo de forma determinística.
    repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)
    repositories {
        google()
        mavenCentral()

        // O Flutter publica os artefatos do engine/embedding neste Maven.
        // Como PREFER_SETTINGS ignora os repositórios adicionados pelos plugins,
        // ele precisa estar declarado explicitamente aqui.
        maven {
            url = uri("https://storage.googleapis.com/download.flutter.io")
        }

        // Repositório privado dos SDKs nativos Mapbox.
        // Configure MAPBOX_DOWNLOADS_TOKEN em ~/.gradle/gradle.properties
        // ou na variável de ambiente de mesmo nome. Nunca versione o token sk.*.
        maven {
            url = uri("https://api.mapbox.com/downloads/v2/releases/maven")
            authentication {
                create<BasicAuthentication>("basic")
            }
            credentials {
                username = "mapbox"
                password = providers.gradleProperty("MAPBOX_DOWNLOADS_TOKEN")
                    .orElse(providers.environmentVariable("MAPBOX_DOWNLOADS_TOKEN"))
                    .orElse(providers.gradleProperty("SDK_REGISTRY_TOKEN"))
                    .orElse(providers.environmentVariable("SDK_REGISTRY_TOKEN"))
                    .orNull
                    ?: throw GradleException(
                        "MAPBOX_DOWNLOADS_TOKEN ausente. Execute o script " +
                            "scripts/configure_mapbox_native_android.ps1 com um token sk.* " +
                            "que possua o escopo Downloads:Read."
                    )
            }
        }
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.13.2" apply false
    // START: FlutterFire Configuration
    id("com.google.gms.google-services") version("4.4.4") apply false
    // END: FlutterFire Configuration
    id("org.jetbrains.kotlin.android") version "2.3.10" apply false
}

include(":app")
