allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.set(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.set(newSubprojectBuildDir)
}

subprojects {
    project.evaluationDependsOn(":app")
    tasks.withType(org.gradle.api.tasks.compile.JavaCompile::class.java).configureEach {
        sourceCompatibility = JavaVersion.VERSION_17.toString()
        targetCompatibility = JavaVersion.VERSION_17.toString()
    }
    tasks.configureEach {
        if (name.contains("Kotlin", ignoreCase = true)) {
            try {
                val ko = javaClass.getMethod("getKotlinOptions").invoke(this)
                ko.javaClass.getMethod("setJvmTarget", String::class.java).invoke(ko, "17")
            } catch (_: Exception) {}
            try {
                val co = javaClass.getMethod("getCompilerOptions").invoke(this)
                val jtProp = co.javaClass.getMethod("getJvmTarget").invoke(co)
                val jvmTargetCls = jtProp.javaClass.classLoader
                    .loadClass("org.jetbrains.kotlin.gradle.dsl.JvmTarget")
                val jvm17 = jvmTargetCls.getMethod("fromTarget", String::class.java)
                    .invoke(null, "17")
                jtProp.javaClass.getMethod("set", Any::class.java).invoke(jtProp, jvm17)
            } catch (_: Exception) {}
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
