import json, sys, subprocess
from pathlib import Path
root = Path(sys.argv[1])
assert subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"],text=True).strip() == "a46cca0a6a1274e9e33c0e750f0f1c1eb1d881ea"
edits = json.loads("{\"app/src/main/kotlin/io/github/jqssun/airplay/Prefs.kt\":[[\"val SERVER_NAME = str(\\\"server_name\\\", \\\"Android AirPlay\\\", restart = true)\",\"val SERVER_NAME = str(\\\"server_name\\\", \\\"TCL Mirror AirPlay\\\", restart = true)\"],[\"val H265 = tri(\\\"h265\\\", restart = true)\",\"val H265 = str(\\\"h265\\\", OFF, restart = true) { it in setOf(AUTO, ON, OFF) }\"],[\"val RESOLUTION = str(\\\"resolution\\\", AUTO, restart = true)\",\"val RESOLUTION = str(\\\"resolution\\\", \\\"1280x720\\\", restart = true)\"],[\"val MAX_FPS = int(\\\"max_fps\\\", 60, 1..Int.MAX_VALUE, restart = true)\",\"val MAX_FPS = int(\\\"max_fps\\\", 30, 1..Int.MAX_VALUE, restart = true)\"],[\"val ADVERTISE_VIDEO = bool(\\\"advertise_video\\\", true, restart = true)\",\"val ADVERTISE_VIDEO = bool(\\\"advertise_video\\\", false, restart = true)\"],[\"val BOOT_AUTO_START = bool(\\\"boot_auto_start\\\", true)\",\"val BOOT_AUTO_START = bool(\\\"boot_auto_start\\\", false)\"]],\"app/src/main/kotlin/io/github/jqssun/airplay/renderer/VideoRenderer.kt\":[[\"        repeat(retries) {\\n            val idx = c.dequeueInputBuffer(FEED_WAIT_US)\",\"        repeat(retries) {\\n            drainOutput()\\n            val idx = c.dequeueInputBuffer(FEED_WAIT_US)\"],[\"                val buf = c.getInputBuffer(idx) ?: return\\n                buf.clear()\\n                buf.put(data)\",\"                val buf = c.getInputBuffer(idx) ?: error(\\\"Decoder input buffer unavailable\\\")\\n                buf.clear()\\n                check(buf.remaining() >= data.size) { \\\"Decoder input buffer too small\\\" }\\n                buf.put(data)\"],[\"            try {\\n                it.stop()\\n                it.release()\\n            } catch (_: Exception) {}\",\"            try { it.stop() } catch (_: Exception) {}\\n            try { it.release() } catch (_: Exception) {}\"],[\"        while (true) {\\n            val idx = c.dequeueOutputBuffer(info, 0)\\n            if (idx < 0) break\\n            _recordOutputFrameTime()\",\"        repeat(24) {\\n            val idx = c.dequeueOutputBuffer(info, 0)\\n            if (idx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED || idx == MediaCodec.INFO_OUTPUT_BUFFERS_CHANGED) return@repeat\\n            if (idx < 0) return\\n            _recordOutputFrameTime()\"],[\"                c.releaseOutputBuffer(idx, _wallBaseNs + (ptsUs - _ptsBaseUs) * 1000L)\",\"                val now = System.nanoTime()\\n                var target = _wallBaseNs + (ptsUs - _ptsBaseUs) * 1000L\\n                if (target < now - 250_000_000L || target > now + 250_000_000L) {\\n                    _ptsBaseUs = ptsUs\\n                    _wallBaseNs = now\\n                    target = now\\n                }\\n                c.releaseOutputBuffer(idx, target.coerceIn(now, now + 33_000_000L))\"]],\"app/src/main/kotlin/io/github/jqssun/airplay/renderer/VideoPipeline.kt\":[[\"            st.updateTexImage()\\n            hasFrame = true\\n            return\",\"            st.updateTexImage()\\n            st.getTransformMatrix(texMatrix)\\n            hasFrame = true\\n            return\"]],\"app/build.gradle.kts\":[[\"applicationId = \\\"io.github.jqssun.airplay\\\"\",\"applicationId = \\\"local.tclmirror.airplay\\\"\"],[\"versionCode = 36\",\"versionCode = 1\"],[\"versionName = \\\"0.0.36\\\"\",\"versionName = \\\"1.0.0-tcl\\\"\"]],\"app/src/main/res/values/strings.xml\":[[\"<string name=\\\"app_name\\\">AirPlay Server</string>\",\"<string name=\\\"app_name\\\">TCL Mirror AirPlay</string>\"]]}")
# Resolve Kotlin and KSP directly and prefer Google's Maven Central mirror on CI.
settings = (root / "settings.gradle.kts").read_text()
assert settings.count("        mavenCentral()") == 2
settings = settings.replace("        mavenCentral()", """        maven { url = uri("https://maven-central.storage-download.googleapis.com/maven2/") }
        mavenCentral()""")
settings = settings.replace("pluginManagement {", """pluginManagement {
    resolutionStrategy {
        eachPlugin {
            val v = requested.version ?: return@eachPlugin
            when (requested.id.id) {
                "org.jetbrains.kotlin.plugin.compose" -> useModule("org.jetbrains.kotlin:compose-compiler-gradle-plugin:$v")
                "com.google.devtools.ksp" -> useModule("com.google.devtools.ksp:symbol-processing-gradle-plugin:$v")
                "com.google.dagger.hilt.android" -> useModule("com.google.dagger:hilt-android-gradle-plugin:$v")
                else -> Unit
            }
        }
    }""", 1)
updated = {"settings.gradle.kts": settings}
for path, changes in edits.items():
    text = (root/path).read_text()
    for old,new in changes:
        if text.count(old)!=1:
            raise ValueError(f"{path}: unexpected match count for {old[:80]}")
        text = text.replace(old,new,1)
    updated[path] = text
for path,text in updated.items():
    (root/path).write_text(text)
print("Patched",len(updated),"files; upstream license retained.")

# TCL Mirror 1.1.0 additions, also copied into the source snapshot.
import shutil
here = Path(__file__).resolve().parent
subprocess.run(["git", "apply", "--whitespace=error", str(here/"tcl-110.patch")], cwd=root, check=True)
for f in ("HapTv.java","TvKeys.java","TvRemote.kt"):
    lang = "java" if f.endswith(".java") else "kotlin"
    rel = Path("app/src/main")/lang/"io/github/jqssun/airplay/service"/f
    (root/rel).parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(here/f,root/rel)
    subprocess.run(["git","add","-N","--",str(rel)],cwd=root,check=True)
