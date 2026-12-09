using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.RegularExpressions;

namespace ShibaPeek {
    internal static class ReleasePackage {
        const string Prefix = "Shiba Peek/";
        static readonly Regex Part = new Regex(@"\A[A-Za-z0-9][A-Za-z0-9_.-]*\z", RegexOptions.CultureInvariant);
        static readonly Regex Device = new Regex(@"\A(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly Regex Checksum = new Regex(@"\A([a-fA-F0-9]{64})[ \t]+\*?Shiba-Peek-Windows\.zip\z", RegexOptions.CultureInvariant);
        internal static void VerifyHash(Stream archive, string manifest) {
            var matches = manifest.Split('\n').Select(l => Checksum.Match(l.TrimEnd('\r'))).Where(m => m.Success).ToArray();
            if (matches.Length != 1) throw new InvalidDataException("Missing or ambiguous Windows package checksum.");
            using (var sha = SHA256.Create()) {
                string hash = BitConverter.ToString(sha.ComputeHash(archive)).Replace("-", "");
                if (!hash.Equals(matches[0].Groups[1].Value, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("Windows package checksum mismatch.");
            }
            archive.Position = 0;
        }
        // Both ZIP paths and existing install paths must stay inside the portable installation.
        internal static void NoLinks(string path) {
            for (var item = new DirectoryInfo(Path.GetFullPath(path)); item != null; item = item.Parent) {
                FileAttributes attr;
                try { attr = File.GetAttributes(item.FullName); }
                catch (FileNotFoundException) { continue; }
                catch (DirectoryNotFoundException) { continue; }
                if ((attr & FileAttributes.ReparsePoint) != 0) throw new IOException("An update path is a link.");
            }
        }
        static bool Owned(string name) {
            if (name.StartsWith("Heads/", StringComparison.Ordinal))
                return name.Split('/').Length == 2 && new[] {".png", ".png.lzms", ".webp", ".json"}.Any(ext => name.EndsWith(ext, StringComparison.Ordinal));
            if (Regex.IsMatch(name, @"\Aruntimes/win-(?:arm64|x64|x86)/native/WebView2Loader\.dll\z")) return true;
            return new[] {"ShibaPeek.exe", "ShibaPeek.exe.config", "Microsoft.Web.WebView2.Core.dll", "Microsoft.Web.WebView2.Wpf.dll",
                "Microsoft.Web.WebView2.WinForms.dll", "APPROVAL-HOOKS.md", "README.md", "Games/shiba-fetch.html", "Games/desktop-fetch.js",
                "Notices/CodexSoftMicro-LICENSE", "Notices/DIY-Desktop-Pet-LICENSE", "Notices/Microsoft-WebView2-LICENSE.txt",
                "tools/install_hooks.py", "tools/shiba_status_hook.py"}.Contains(name);
        }
        internal static List<string> Extract(Stream archive, string dest) {
            NoLinks(dest);
            var files = new List<string>();
            var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            long total = 0;
            using (var zip = new ZipArchive(archive, ZipArchiveMode.Read, true)) {
                if (zip.Entries.Count > 4096) throw new InvalidDataException("Too many package entries.");
                foreach (var e in zip.Entries) {
                    var entry = e.FullName;
                    if (!entry.StartsWith(Prefix, StringComparison.Ordinal) || entry.Length > 240) throw new InvalidDataException("Unexpected package root.");
                    var name = entry.Substring(Prefix.Length).TrimEnd('/');
                    int type = (e.ExternalAttributes >> 16) & 0xF000;
                    if ((type != 0 && type != 0x8000 && type != 0x4000) || (e.ExternalAttributes & (int)FileAttributes.ReparsePoint) != 0)
                        throw new InvalidDataException("Unsupported link or special file.");
                    if (entry == Prefix) continue;
                    if (name.Split('/').Any(s => s.Length > 100 || !Part.IsMatch(s) || s.EndsWith(".", StringComparison.Ordinal) || Device.IsMatch(s)) || !paths.Add(name))
                        throw new InvalidDataException("Unsafe or duplicate package path.");
                    if (entry.EndsWith("/", StringComparison.Ordinal)) continue;
                    if (!Owned(name) || e.Length < 0 || e.Length > 96L * 1024 * 1024 || (total += e.Length) > 384L * 1024 * 1024)
                        throw new InvalidDataException("Unexpected or oversized package file.");
                    var path = Path.Combine(dest, name);
                    NoLinks(path); Directory.CreateDirectory(Path.GetDirectoryName(path));
                    using (var input = e.Open()) using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                        var buffer = new byte[65536]; long remaining = e.Length;
                        while (remaining > 0) {
                            int n = input.Read(buffer, 0, (int)Math.Min(remaining, buffer.Length));
                            if (n == 0) throw new InvalidDataException("Incomplete archive entry.");
                            output.Write(buffer, 0, n); remaining -= n;
                        }
                        if (input.ReadByte() != -1) throw new InvalidDataException("Oversized archive entry.");
                    }
                    files.Add(name);
                }
            }
            foreach (var required in new[] {"ShibaPeek.exe", "Games/shiba-fetch.html", "Games/desktop-fetch.js", "Microsoft.Web.WebView2.Wpf.dll", "Microsoft.Web.WebView2.Core.dll"})
                if (!files.Contains(required)) throw new InvalidDataException("Incomplete Windows package.");
            if (!files.Any(p => p == "Heads/rest.png" || p == "Heads/rest.png.lzms")) throw new InvalidDataException("Missing pet artwork.");
            return files;
        }
        internal static Version VersionOf(string exe) {
            if (!String.Equals(AssemblyName.GetAssemblyName(exe).Name, "ShibaPeek", StringComparison.Ordinal)) throw new InvalidDataException("Unexpected application identity.");
            return ReleaseFeed.ParseVersion(FileVersionInfo.GetVersionInfo(exe).ProductVersion);
        }
        internal static void RequireUpgrade(Version installed, Version selected, Version candidate) {
            if (installed == null || selected == null || candidate != selected || selected <= installed) throw new InvalidDataException("The selected release must match the package and be newer than the running application.");
        }
        // Every destructive change has a same-volume backup before the next operation begins.
        internal static void Apply(string target, string fresh, string backup, IList<string> files, Action launch) {
            NoLinks(backup);
            var undo = new Stack<Action>();
            Action<string> removeOld = name => {
                string old = Path.Combine(target, name); NoLinks(old);
                if (!File.Exists(old)) return;
                string saved = Path.Combine(backup, name); NoLinks(saved);
                Directory.CreateDirectory(Path.GetDirectoryName(saved));
                File.Move(old, saved);
                undo.Push(() => File.Move(saved, old));
            };
            try {
                foreach (var name in files.OrderBy(n => n == "ShibaPeek.exe" ? 1 : 0)) {
                    string src = Path.Combine(fresh, name), dst = Path.Combine(target, name);
                    NoLinks(dst); NoLinks(src);
                    Directory.CreateDirectory(Path.GetDirectoryName(dst));
                    // A previous package may have used compressed artwork for the same sprite.
                    if (name.StartsWith("Heads/", StringComparison.Ordinal) && name.EndsWith(".png", StringComparison.Ordinal) && !files.Contains(name + ".lzms"))
                        removeOld(name + ".lzms");
                    if (File.Exists(dst)) {
                        var saved = Path.Combine(backup, name); NoLinks(saved); Directory.CreateDirectory(Path.GetDirectoryName(saved));
                        File.Replace(src, dst, saved); undo.Push(() => File.Replace(saved, dst, null));
                    } else { File.Move(src, dst); undo.Push(() => File.Delete(dst)); }
                }
                launch();
            } catch (Exception failure) {
                var errors = new List<Exception>();
                while (undo.Count > 0) { try { undo.Pop()(); } catch (Exception e) { errors.Add(e); } }
                if (errors.Count > 0) { errors.Insert(0, failure); throw new AggregateException("Rollback incomplete. Backup retained at " + backup, errors); }
                throw;
            }
        }
    }
}
