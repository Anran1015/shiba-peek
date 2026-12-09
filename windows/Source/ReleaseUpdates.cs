using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Reflection;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

namespace ShibaPeek {
    internal static class ReleaseFeed {
        const string Api = "https://api.github.com/repos/Anran1015/shiba-peek/releases/latest";
        const string TagPages = "https://github.com/Anran1015/shiba-peek/releases/tag/v";
        const int MaxBytes = 512 * 1024;
        static readonly Regex Triplet = new Regex(@"\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\z", RegexOptions.CultureInvariant);

        internal static Version ParseVersion(string text) {
            Version result;
            return text != null && text.Length <= 32 && Triplet.IsMatch(text) && Version.TryParse(text, out result) ? result : null;
        }

        internal static Version InstalledProductVersion {
            get {
                var info = typeof(ReleaseFeed).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>();
                return ParseVersion(info == null ? null : info.InformationalVersion);
            }
        }

        internal static Uri Page(Version version) { return new Uri(TagPages + version.ToString(3)); }

        [DataContract] sealed class Release {
            [DataMember(Name="tag_name", IsRequired=true)] public string Tag { get; set; }
            [DataMember(Name="draft", IsRequired=true)] public bool Draft { get; set; }
            [DataMember(Name="prerelease", IsRequired=true)] public bool Prerelease { get; set; }
            [DataMember(Name="published_at", IsRequired=true)] public string Published { get; set; }
            [DataMember(Name="assets", IsRequired=true)] public Asset[] Assets { get; set; }
        }
        [DataContract] sealed class Asset {
            [DataMember(Name="name")] public string Name { get; set; }
            [DataMember(Name="state")] public string State { get; set; }
            [DataMember(Name="size")] public long Size { get; set; }
        }
        internal static Version Parse(Stream json) {
            try {
                var release = (Release)new DataContractJsonSerializer(typeof(Release)).ReadObject(json);
                DateTimeOffset published;
                if (release == null || release.Draft || release.Prerelease ||
                    !DateTimeOffset.TryParse(release.Published, CultureInfo.InvariantCulture, DateTimeStyles.None, out published) ||
                    release.Tag == null || !release.Tag.StartsWith("v", StringComparison.Ordinal) || release.Assets == null ||
                    !release.Assets.Any(a => a != null && a.Name == "Shiba-Peek-Windows.zip" && a.State == "uploaded" && a.Size > 0)) return null;
                return ParseVersion(release.Tag.Substring(1));
            } catch (SerializationException) { return null; }
            catch (XmlException) { return null; }
            catch (FormatException) { return null; }
        }

        internal static async Task<Version> Latest(CancellationToken cancellation) {
            // Exactly one anonymous GET. Do not follow redirects or use URLs from the response.
            using (var handler = new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false, UseDefaultCredentials = false })
            using (var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(10), MaxResponseContentBufferSize = MaxBytes })
            using (var request = new HttpRequestMessage(HttpMethod.Get, Api)) {
                request.Headers.UserAgent.ParseAdd("Shiba-Peek");
                request.Headers.Accept.ParseAdd("application/vnd.github+json");
                using (var response = await client.SendAsync(request, cancellation).ConfigureAwait(false)) {
                    if (!response.IsSuccessStatusCode) return null;
                    using (var json = await response.Content.ReadAsStreamAsync().ConfigureAwait(false)) return Parse(json);
                }
            }
        }
    }

    // Owned by the UI dispatcher. Await restores its context before any preference or UI change.
    internal sealed class ReleaseChecks : IDisposable {
        static readonly TimeSpan Interval = TimeSpan.FromDays(1);
        readonly Version installed;
        readonly Func<CancellationToken,Task<Version>> query;
        readonly Func<ReleaseChecks,bool> save;
        readonly Action<Version> notify;
        CancellationTokenSource request;
        bool disposed;
        internal bool Enabled { get; private set; }
        internal Version LastNotified { get; private set; }
        internal Version LastDismissed { get; private set; }
        internal Version Badge { get { return HasNewer && (LastDismissed == null || LastNotified > LastDismissed) ? LastNotified : null; } }
        internal DateTime LastCheckUtc { get; private set; }
        internal bool HasNewer { get { return Enabled && installed != null && LastNotified != null && LastNotified > installed; } }

        internal ReleaseChecks(Version installed, bool enabled, DateTime lastCheckUtc, Version lastNotified,
                               Func<CancellationToken,Task<Version>> query, Func<ReleaseChecks,bool> save, Action<Version> notify, Version lastDismissed = null) {
            this.installed = installed; Enabled = installed != null && enabled; LastCheckUtc = lastCheckUtc; LastNotified = lastNotified;
            LastDismissed = lastDismissed;
            this.query = query; this.save = save; this.notify = notify;
        }
        internal TimeSpan UntilNext(DateTime utc) {
            var age = utc - LastCheckUtc;
            return age < TimeSpan.Zero || age >= Interval ? TimeSpan.Zero : Interval - age;
        }
        internal Task SetEnabled(bool value, DateTime utc) {
            if (disposed || Enabled == value || (value && installed == null)) return Task.CompletedTask;
            Enabled = value;
            CancelPending();
            if (!save(this) && value) Enabled = false;
            return Enabled ? Check(utc, true) : Task.CompletedTask;
        }
        internal async Task Check(DateTime utc, bool immediate = false) {
            if (disposed || !Enabled || installed == null || request != null || (!immediate && UntilNext(utc) > TimeSpan.Zero)) return;
            using (var current = new CancellationTokenSource()) {
                request = current;
                try {
                    LastCheckUtc = utc;
                    save(this);
                    var latest = await query(current.Token);
                    if (disposed || !Enabled || !ReferenceEquals(current, request) || latest == null || latest <= installed ||
                        (LastNotified != null && latest <= LastNotified)) return;
                    var previous = LastNotified;
                    LastNotified = latest;
                    if (save(this)) notify(latest);
                    else LastNotified = previous;
                } catch (OperationCanceledException) { }
                catch (HttpRequestException) { }
                catch (IOException) { }
                finally { if (ReferenceEquals(request, current)) request = null; }
            }
        }
        internal void Dismiss(Version version) {
            if (version == null || version != Badge) return;
            LastDismissed = version;
            save(this);
        }
        void CancelPending() {
            var old = request; request = null;
            if (old != null) old.Cancel();
        }
        public void Dispose() { disposed = true; CancelPending(); }
    }
}
