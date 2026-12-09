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
        internal const string WindowsZip = "Shiba-Peek-Windows.zip";
        internal const string Checksums = "SHA256SUMS.txt";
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
                    !(new[] { WindowsZip, Checksums }).All(name => release.Assets.Count(a => a != null && a.Name == name && a.State == "uploaded" && a.Size > 0) == 1)) return null;
                return ParseVersion(release.Tag.Substring(1));
            } catch (SerializationException) { return null; }
            catch (XmlException) { return null; }
            catch (FormatException) { return null; }
        }

        internal static async Task<Version> Latest(CancellationToken cancellation) {
            using (var client = ReleaseAssets.Client(TimeSpan.FromSeconds(10))) {
                client.MaxResponseContentBufferSize = MaxBytes;
                try {
                    using (var request = new HttpRequestMessage(HttpMethod.Get, Api)) {
                        request.Headers.Accept.ParseAdd("application/vnd.github+json");
                        using (var response = await client.SendAsync(request, cancellation).ConfigureAwait(false)) {
                            if (response.IsSuccessStatusCode) {
                                using (var json = await response.Content.ReadAsStreamAsync().ConfigureAwait(false)) return Parse(json);
                            }
                            int status = (int)response.StatusCode;
                            if (status != 403 && status != 429 && status < 500) return null;
                        }
                    }
                } catch (HttpRequestException) { }
                catch (TaskCanceledException) when (!cancellation.IsCancellationRequested) { }
                cancellation.ThrowIfCancellationRequested();
                return await ReleaseAssets.Fallback(client, cancellation).ConfigureAwait(false);
            }
        }
    }

    internal enum CheckResult { Skipped, Current, Available, Failed }

    // Owned by the UI dispatcher. Await restores its context before any preference or UI change.
    internal sealed class ReleaseChecks : IDisposable {
        static readonly TimeSpan Interval = TimeSpan.FromDays(1);
        readonly Version installed;
        readonly Func<CancellationToken,Task<Version>> query;
        readonly Func<ReleaseChecks,bool> save;
        readonly Action<Version> notify;
        CancellationTokenSource request;
        Task<CheckResult> pending;
        bool disposed;
        internal Version LastNotified { get; private set; }
        internal Version LastDismissed { get; private set; }
        internal Version Badge { get { return HasNewer && (LastDismissed == null || LastNotified > LastDismissed) ? LastNotified : null; } }
        internal DateTime LastCheckUtc { get; private set; }
        internal bool HasNewer { get { return installed != null && LastNotified != null && LastNotified > installed; } }

        internal ReleaseChecks(Version installed, DateTime lastCheckUtc, Version lastNotified,
                               Func<CancellationToken,Task<Version>> query, Func<ReleaseChecks,bool> save, Action<Version> notify, Version lastDismissed = null) {
            this.installed = installed; LastCheckUtc = lastCheckUtc; LastNotified = lastNotified;
            LastDismissed = lastDismissed;
            this.query = query; this.save = save; this.notify = notify;
        }
        internal TimeSpan UntilNext(DateTime utc) {
            var age = utc - LastCheckUtc;
            return age < TimeSpan.Zero || age >= Interval ? TimeSpan.Zero : Interval - age;
        }
        internal Task<CheckResult> Check(DateTime utc, bool manual = false) {
            if (disposed || installed == null) return Task.FromResult(CheckResult.Failed);
            if (pending != null && !pending.IsCompleted) return pending;
            if (!manual && UntilNext(utc) > TimeSpan.Zero) return Task.FromResult(CheckResult.Skipped);
            return pending = Query(utc);
        }
        async Task<CheckResult> Query(DateTime utc) {
            using (var current = new CancellationTokenSource()) {
                request = current;
                try {
                    LastCheckUtc = utc;
                    save(this);
                    var latest = await query(current.Token);
                    if (disposed || current.IsCancellationRequested || latest == null) return CheckResult.Failed;
                    var previous = LastNotified;
                    LastNotified = latest > installed ? latest : null;
                    save(this);
                    if (HasNewer && LastNotified != previous) notify(LastNotified);
                    return HasNewer ? CheckResult.Available : CheckResult.Current;
                } catch (OperationCanceledException) { return CheckResult.Failed; }
                catch (HttpRequestException) { return CheckResult.Failed; }
                catch (IOException) { return CheckResult.Failed; }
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
