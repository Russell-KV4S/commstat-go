import com.android.build.api.artifact.SingleArtifact
import com.flutter.gradle.tasks.CopyFlutterApksTask
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseApplicationId = providers.gradleProperty("commstatReleaseApplicationId")
    .orElse("com.kv4s.commstatgo")
val signingFile = providers.environmentVariable("COMMSTAT_GO_ANDROID_SIGNING_PROPERTIES")
    .orNull
    ?.takeIf { it.isNotBlank() }
    ?.let { file(it) }
val releaseSigning = signingFile?.let { config ->
    require(config.isFile) { "The Android release signing properties file could not be read." }
    Properties().apply {
        config.inputStream().use { load(it) }
        require(listOf("storeFile", "storePassword", "keyAlias", "keyPassword").all {
            !getProperty(it).isNullOrBlank()
        }) { "The Android signing properties must provide storeFile, storePassword, keyAlias, and keyPassword." }
    }
}

android {
    namespace = "com.example.commstat_go"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Retain the existing package for debug and profile upgrades.
        applicationId = "com.example.commstat_go"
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

    signingConfigs {
        if (signingFile != null && releaseSigning != null) {
            create("release") {
                val key = signingFile.parentFile.resolve(releaseSigning.getProperty("storeFile"))
                require(key.isFile) { "The Android signing keystore could not be read." }
                storeFile = key
                storePassword = releaseSigning.getProperty("storePassword")
                keyAlias = releaseSigning.getProperty("keyAlias")
                keyPassword = releaseSigning.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
        }
    }
}

androidComponents.onVariants(androidComponents.selector().withBuildType("release")) { variant ->
    variant.applicationId.set(releaseApplicationId)
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Flutter's CLI looks for finished Android packages under the project build directory.
val flutterBuildDir = rootProject.layout.projectDirectory.dir("../build")
val flutterAppOutputs = flutterBuildDir.dir("app/outputs")
if (rootProject.layout.buildDirectory.get().asFile != flutterBuildDir.asFile) {
    androidComponents.onVariants { variant ->
        val variantTaskName = variant.name.replaceFirstChar { it.uppercaseChar() }
        val flutterApks = tasks.withType<CopyFlutterApksTask>().matching {
            it.name == "copyFlutterApks$variantTaskName"
        }
        val mirrorApks = tasks.register<Copy>("mirrorFlutterApks$variantTaskName") {
            dependsOn(flutterApks)
            from(flutterApks)
            into(flutterAppOutputs.dir("flutter-apk"))
        }
        tasks.matching { it.name == "assemble$variantTaskName" }.configureEach {
            finalizedBy(mirrorApks)
        }

        val copyBundle = tasks.register<Copy>("copyFlutterBundle$variantTaskName") {
            from(variant.artifacts.get(SingleArtifact.BUNDLE))
            into(flutterAppOutputs.dir("bundle/${variant.name}"))
        }
        tasks.matching { it.name == "bundle$variantTaskName" }.configureEach {
            finalizedBy(copyBundle)
        }
    }
}
