using System;

namespace ShibaPeek {
    internal enum TaskSource { Off, Codex, Copilot }

    internal static class TaskSources {
        internal static TaskSource Restore(object stored, object oldEnabled) {
            if (stored == null) return Equals(oldEnabled, 1) ? TaskSource.Codex : TaskSource.Off;
            return Equals(stored, "codex") ? TaskSource.Codex : Equals(stored, "copilot") ? TaskSource.Copilot : TaskSource.Off;
        }
        internal static string Title(this TaskSource source) {
            return source == TaskSource.Codex ? "Codex" : source == TaskSource.Copilot ? "GitHub Copilot" : PetLanguage.Text("Off", "关闭");
        }
        internal static string SessionLink(this TaskSource source, Guid id) {
            if (id == Guid.Empty || source == TaskSource.Off) return null;
            return (source == TaskSource.Copilot ? "ghapp://sessions/" : "codex://threads/") + id.ToString("D");
        }
    }
}
