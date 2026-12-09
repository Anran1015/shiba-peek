using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security;
using Microsoft.Win32;

namespace ShibaPeek {
    internal static class PetLanguage {
        internal const string SystemChoice = "system";
        internal const string PreferenceKey = "petLanguage";
        internal static string Choice { get; private set; } = SystemChoice;
        static string effective = Match(new[] {CultureInfo.CurrentUICulture.Name});

        internal static string Text(string english, string chinese) { return effective == "zh" ? chinese : english; }

        internal static string Match(IEnumerable<string> tags) {
            foreach (var tag in tags) {
                if (String.IsNullOrEmpty(tag)) continue;
                string primary = tag.Split('-', '_')[0].ToLowerInvariant();
                if (primary == "zh" || primary == "en") return primary;
            }
            return "en";
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        static extern bool GetUserPreferredUILanguages(uint flags, out uint count, [Out] char[] buffer, ref uint length);

        static string SystemLanguage() {
            // MUI_LANGUAGE_NAME returns the user's display languages in preference order.
            uint size = 0, count;
            if (Environment.OSVersion.Platform == PlatformID.Win32NT &&
                GetUserPreferredUILanguages(8, out count, null, ref size) && size > 1) {
                var buffer = new char[size];
                if (GetUserPreferredUILanguages(8, out count, buffer, ref size)) {
                    return Match(new string(buffer).Split((char)0));
                }
            }
            return Match(new[] {CultureInfo.CurrentUICulture.Name});
        }

        static string Supported(string value) { return value == "en" || value == "zh" ? value : null; }
        internal static void Initialize(string saved, string[] args) {
            string chosen = Supported(saved) ?? SystemChoice;
            int flag = Array.IndexOf(args, "--lang");
            if (flag >= 0 && flag + 1 < args.Length) chosen = Supported(args[flag + 1]) ?? chosen;
            Select(chosen);
        }
        internal static void Select(string choice) {
            Choice = Supported(choice) ?? SystemChoice;
            effective = Choice == SystemChoice ? SystemLanguage() : Choice;
        }
        internal static bool RefreshSystem() {
            if (Choice != SystemChoice) return false;
            string next = SystemLanguage();
            if (effective == next) return false;
            effective = next;
            return true;
        }
        internal static string ReadPreference(string path) {
            try {
                using (var key = Registry.CurrentUser.OpenSubKey(path)) return key == null ? null : key.GetValue(PreferenceKey) as string;
            } catch (Exception e) when (e is IOException || e is UnauthorizedAccessException || e is SecurityException) { return null; }
        }
    }
}
