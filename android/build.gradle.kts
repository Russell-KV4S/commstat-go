import java.security.MessageDigest

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val localAppData = providers.environmentVariable("LOCALAPPDATA").orNull
val projectBuildDir = rootProject.layout.projectDirectory.dir("../build")
val newBuildDir = if (System.getProperty("os.name").startsWith("Windows") && !localAppData.isNullOrBlank()) {
    // A short, machine-local path keeps generated Android files out of sync folders.
    val projectKey = MessageDigest.getInstance("SHA-256")
        .digest(rootProject.projectDir.canonicalPath.toByteArray(Charsets.UTF_8))
        .take(6)
        .joinToString("") { "%02x".format(it) }
    rootProject.layout.projectDirectory.dir("$localAppData/CommStatGo/android/$projectKey")
} else {
    projectBuildDir
}
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
