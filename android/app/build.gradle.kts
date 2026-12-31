import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The key that signs the app. Android accepts an update only if it is signed
// with the same key, so key.properties and the key file must be kept safe.
// Neither is in git. See README.md.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "com.sapieonic.everybit"
    // The health package needs 37, which is newer than Flutter's own default.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Reminders use Java's newer date classes on older phones.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // Never change this: Android would treat it as a different app.
        applicationId = "com.sapieonic.everybit"
        // Android 8, the oldest version Health Connect supports.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keyProps.containsKey("storeFile")) {
            create("everybit") {
                storeFile = rootProject.file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        // Development builds are a separate app. Otherwise `flutter run` would
        // uninstall the real one, whose signature differs, and its entries.
        debug {
            applicationIdSuffix = ".dev"
        }
        getByName("profile") {
            applicationIdSuffix = ".dev"
        }
        release {
            // Without the key file the build stays unsigned and will not
            // install. That is better than an app you can never update.
            signingConfig = signingConfigs.findByName("everybit")
        }
    }

    // The unit tests see the app's own texts, layouts and manifest.
    testOptions.unitTests.isIncludeAndroidResources = true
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Explain: Gemini Nano, which runs on the phone. See PhoneAi.kt.
    implementation("com.google.mlkit:genai-prompt:1.0.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    // Writes test records, in development builds only. The same version as the
    // health package uses.
    debugImplementation("androidx.health.connect:connect-client:1.2.0-alpha06")
    // Robolectric runs Android's own code on the computer. Only for the tests.
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.18.1")
    // Stands in for Flutter's engine, which is not made for the computer's Java.
    testImplementation("org.mockito:mockito-core:5.20.0")
    // Runs what the widget hands to Android, at once. As in home_widget.
    testImplementation("androidx.work:work-testing:2.11.2")
}

// Lets the tests read the manifest of the release app, as all packages together
// make it. See ReleaseManifestTest.kt. That needs no signing key.
abstract class ReleaseManifest : CommandLineArgumentProvider {
    @get:InputFile
    @get:PathSensitive(PathSensitivity.NONE)
    abstract val file: RegularFileProperty

    override fun asArguments() = listOf("-DreleaseManifest=${file.get().asFile}")
}

val releaseManifest = objects.newInstance<ReleaseManifest>()

androidComponents.onVariants(androidComponents.selector().withBuildType("release")) {
    releaseManifest.file.set(it.artifacts.get(com.android.build.api.artifact.SingleArtifact.MERGED_MANIFEST))
}

tasks.withType<Test>().configureEach {
    maxHeapSize = "2g"
    jvmArgumentProviders += releaseManifest
    // NamesTest.kt compares names with the Dart files, so a change there counts.
    inputs.dir(rootProject.file("../lib")).withPathSensitivity(PathSensitivity.RELATIVE)
}
