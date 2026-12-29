package com.recedit.xyz

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.util.UUID

/**
 * Manages app-specific RECedit project directories, atomic metadata writes with backup,
 * library CRUD, preferences, and MediaStore gallery export.
 */
class ProjectStorageService(private val context: Context) {
    private val prefs = context.getSharedPreferences("recedit_prefs", Context.MODE_PRIVATE)

    init { adoptOldNames() }

    // The app was called FrameCast before. Projects found in both folders stay where they are.
    private fun adoptOldNames() {
        val old = File(context.filesDir, "FrameCast")
        if (old.exists() && !old.renameTo(File(context.filesDir, "RECedit"))) {
            File(old, "Projects").listFiles()?.forEach { project ->
                val target = File(rootDir, project.name)
                if (!target.exists()) project.renameTo(target)
            }
        }
        val saved = context.getSharedPreferences("framecast_prefs", Context.MODE_PRIVATE).getString("json", null)
        if (saved != null && !prefs.contains("json")) setPreferences(saved)
    }

    val rootDir: File
        get() = File(context.filesDir, "RECedit/Projects").apply { mkdirs() }

    fun projectDir(id: String): File = File(rootDir, id)
    fun mediaDir(id: String): File = File(projectDir(id), "Media").apply { mkdirs() }
    fun cacheDir(id: String): File = File(projectDir(id), "Cache").apply { mkdirs() }
    fun backupFile(id: String): File = File(projectDir(id), "Backups/previous.json").apply {
        parentFile?.mkdirs()
    }
    fun metadataFile(id: String): File = File(projectDir(id), "project.json")

    fun createProject(name: String, layoutJson: String?): JSONObject {
        val id = UUID.randomUUID().toString()
        val nowSec = System.currentTimeMillis() / 1000.0
        val layout = if (!layoutJson.isNullOrBlank()) JSONObject(layoutJson) else defaultTutorialLayout()
        val project = JSONObject().apply {
            put("id", id)
            put("name", name)
            put("version", 2)
            put("created", nowSec)
            put("modified", nowSec)
            put("duration", 0)
            put("width", layout.optInt("width", 1920))
            put("height", layout.optInt("height", 1080))
            put("fps", 30.0)
            put("channels", 1)
            put("audioRate", 48000)
            put("flattened", false)
            put("trash", false)
            put("status", "recording")
            put("bytes", 0L)
            put("sources", JSONArray())
            put("initialLayout", JSONObject(layout.toString()))
            put("edit", JSONObject().apply {
                put("ranges", JSONArray().put(JSONArray().put(0).put(1000)))
                put("volume", 1.0)
                put("muted", false)
                put("markers", JSONArray())
                put("layout", layout)
            })
        }
        saveAtomic(project)
        return project
    }

    fun saveAtomic(project: JSONObject) {
        val id = project.getString("id")
        val target = metadataFile(id).apply { parentFile?.mkdirs() }
        if (target.exists()) {
            target.copyTo(backupFile(id), overwrite = true)
        }
        val tmp = File(target.parentFile, "project.json.tmp")
        tmp.writeText(project.toString(2))
        if (!tmp.renameTo(target)) {
            target.writeText(project.toString(2))
            tmp.delete()
        }
    }

    fun loadProject(id: String): JSONObject? {
        val file = metadataFile(id)
        if (!file.exists()) return null
        return try {
            JSONObject(file.readText())
        } catch (_: Exception) {
            val backup = backupFile(id)
            if (backup.exists()) JSONObject(backup.readText()) else null
        }
    }

    fun listProjects(): List<String> {
        val dirs = rootDir.listFiles()?.filter { it.isDirectory } ?: return emptyList()
        val items = mutableListOf<JSONObject>()
        for (dir in dirs) {
            val project = loadProject(dir.name) ?: continue
            items.add(project)
        }
        items.sortByDescending { it.optDouble("modified", 0.0) }
        return items.map { it.toString() }
    }

    fun manage(id: String, action: LibraryAction, name: String): String {
        val project = loadProject(id) ?: throw IllegalArgumentException("Project not found")
        when (action) {
            LibraryAction.RENAME -> {
                project.put("name", name)
                project.put("modified", System.currentTimeMillis() / 1000.0)
                saveAtomic(project)
                return id
            }
            LibraryAction.DUPLICATE -> {
                val copyId = UUID.randomUUID().toString()
                projectDir(id).copyRecursively(projectDir(copyId), overwrite = true)
                val copy = JSONObject(project.toString()).apply {
                    put("id", copyId)
                    put("name", "${project.optString("name", "Recording")} Copy")
                    val now = System.currentTimeMillis() / 1000.0
                    put("created", now)
                    put("modified", now)
                }
                saveAtomic(copy)
                return copyId
            }
            LibraryAction.TRASH -> {
                project.put("trash", true)
                project.put("modified", System.currentTimeMillis() / 1000.0)
                saveAtomic(project)
                return id
            }
            LibraryAction.RESTORE -> {
                project.put("trash", false)
                project.put("modified", System.currentTimeMillis() / 1000.0)
                saveAtomic(project)
                return id
            }
            LibraryAction.DELETE_PERMANENTLY -> {
                projectDir(id).deleteRecursively()
                return id
            }
            LibraryAction.RECOVER -> {
                val backup = backupFile(id)
                if (backup.exists()) {
                    val restored = JSONObject(backup.readText()).apply {
                        put("status", "ready")
                        put("modified", System.currentTimeMillis() / 1000.0)
                    }
                    saveAtomic(restored)
                }
                return id
            }
            LibraryAction.REVEAL -> {
                return projectDir(id).absolutePath
            }
        }
    }

    fun storageInfo(): String {
        val stat = StatFs(context.filesDir.absolutePath)
        val free = stat.availableBytes
        val used = rootDir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
        return JSONObject().apply {
            put("path", rootDir.absolutePath)
            put("used", used)
            put("free", free)
            put("mode", "android-app-storage")
            put("offline", JSONArray())
        }.toString()
    }

    fun getPreferences(): String = prefs.getString("json", "{}") ?: "{}"

    fun setPreferences(json: String) {
        prefs.edit().putString("json", json).apply()
    }

    fun saveToGallery(sourceMp4: File, displayName: String): String {
        val cleanName = displayName.replace(Regex("[/\\\\:]"), "-") +
            if (displayName.endsWith(".mp4")) "" else ".mp4"
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, cleanName)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/RECedit")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Could not create MediaStore entry")
        resolver.openOutputStream(uri)?.use { out ->
            FileInputStream(sourceMp4).use { input -> input.copyTo(out) }
        } ?: throw IllegalStateException("Could not open MediaStore output stream")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Video.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    fun findSourceFile(projectId: String, kind: String): File? {
        val dir = mediaDir(projectId)
        val candidates = listOf("$kind.mp4", "$kind.m4a", "$kind.mov", "sources.mp4", "sources.mov")
        for (c in candidates) {
            val f = File(dir, c)
            if (f.exists() && f.length() > 0) return f
        }
        return null
    }

    fun defaultTutorialLayout(): JSONObject {
        fun layer(x: Double, y: Double, w: Double, h: Double, fill: Boolean = false) = JSONObject().apply {
            put("x", x)
            put("y", y)
            put("width", w)
            put("height", h)
            put("fill", fill)
            put("radius", 32.0)
            put("shape", "rounded")
            put("visible", true)
            put("mirror", false)
            put("locked", true)
            put("matte", "0D1721")
            put("border", 0.0)
            put("borderColor", "FFFFFF")
            put("padding", 0.0)
        }
        return JSONObject().apply {
            put("width", 1920.0)
            put("height", 1080.0)
            put("color", "0D1721")
            put("screen", layer(6.0, 8.0, 1632.0, 1064.0, false))
            put("camera", layer(1646.0, 810.0, 262.0, 262.0, true))
        }
    }
}
