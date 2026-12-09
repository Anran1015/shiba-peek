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
        internal static string SessionLink(this TaskSource source, Guid id, string hostId=null) {
            if (id == Guid.Empty || source == TaskSource.Off) return null;
            if (!string.IsNullOrEmpty(hostId)) {
                if (source != TaskSource.Codex || !System.Text.RegularExpressions.Regex.IsMatch(hostId, @"\Aremote-ssh-discovered:[A-Za-z0-9][A-Za-z0-9._-]{0,252}\z")) return null;
                return "codex://threads/" + id.ToString("D") + "?hostId=" + Uri.EscapeDataString(hostId);
            }
            return (source == TaskSource.Copilot ? "ghapp://sessions/" : "codex://threads/") + id.ToString("D");
        }
    }
}
