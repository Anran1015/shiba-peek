using System;
using System.IO;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

namespace ShibaPeek {
    internal static class ReleaseAssets {
        const string Repo = "https://github.com/Anran1015/shiba-peek/releases/";
        internal static HttpClient Client(TimeSpan timeout) {
            var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false, UseDefaultCredentials = false }) { Timeout = timeout };
            client.DefaultRequestHeaders.UserAgent.ParseAdd("Shiba-Peek");
            return client;
        }
        internal static Uri Asset(Version version, string name) {
            if (ReleaseFeed.ParseVersion(version.ToString()) == null || (name != ReleaseFeed.WindowsZip && name != ReleaseFeed.Checksums))
                throw new InvalidDataException("Invalid release asset.");
            return new Uri(Repo + "download/v" + version.ToString(3) + "/" + name);
        }
        internal static Version OfficialTag(Uri location) {
            const string prefix = Repo + "tag/v";
            return location != null && location.IsAbsoluteUri && location.AbsoluteUri.StartsWith(prefix, StringComparison.Ordinal)
                ? ReleaseFeed.ParseVersion(location.AbsoluteUri.Substring(prefix.Length)) : null;
        }
        internal static bool IsDelivery(Uri u) {
            return u != null && u.IsAbsoluteUri && u.Scheme == "https" && u.IsDefaultPort && u.UserInfo.Length == 0 && u.Fragment.Length == 0 &&
                (u.Host == "release-assets.githubusercontent.com" || u.Host == "objects.githubusercontent.com") &&
                (u.AbsolutePath.StartsWith("/github-production-release-asset/", StringComparison.Ordinal) ||
                 u.AbsolutePath.StartsWith("/github-production-release-asset-2e65be/", StringComparison.Ordinal));
        }
        internal static async Task<HttpResponseMessage> Open(HttpClient client, HttpMethod method, Version version, string name, CancellationToken token) {
            var uri = Asset(version, name);
            for (int attempt = 0; attempt < 3; attempt++) {
                using (var request = new HttpRequestMessage(method, uri)) {
                    var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token).ConfigureAwait(false);
                    if (response.IsSuccessStatusCode) return response;
                    using (response) {
                        int code = (int)response.StatusCode;
                        if (code != 301 && code != 302 && code != 303 && code != 307 && code != 308) response.EnsureSuccessStatusCode();
                        uri = response.Headers.Location;
                        if (!IsDelivery(uri)) throw new HttpRequestException("Unexpected release asset location.");
                    }
                }
            }
            throw new HttpRequestException("Too many asset redirects.");
        }
        internal static async Task<Version> Fallback(HttpClient client, CancellationToken token) {
            using (var request = new HttpRequestMessage(HttpMethod.Head, Repo + "latest"))
            using (var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token).ConfigureAwait(false)) {
                int status = (int)response.StatusCode;
                if (status != 301 && status != 302 && status != 303 && status != 307 && status != 308) return null;
                var version = OfficialTag(response.Headers.Location);
                if (version == null) return null;
                foreach (var name in new[] { ReleaseFeed.WindowsZip, ReleaseFeed.Checksums })
                    using (var asset = await Open(client, HttpMethod.Head, version, name, token).ConfigureAwait(false))
                        if (asset.Content.Headers.ContentLength == 0) return null;
                return version;
            }
        }
        internal static async Task Download(HttpClient client, Version version, string name, string output, long max, CancellationToken token) {
            using (var response = await Open(client, HttpMethod.Get, version, name, token).ConfigureAwait(false)) {
                if (response.Content.Headers.ContentLength > max) throw new InvalidDataException("Oversized release asset.");
                using (var src = await response.Content.ReadAsStreamAsync().ConfigureAwait(false))
                using (var dst = new FileStream(output, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, true)) {
                    var buffer = new byte[65536]; long total = 0; int size;
                    while ((size = await src.ReadAsync(buffer, 0, buffer.Length, token).ConfigureAwait(false)) > 0) {
                        if ((total += size) > max) throw new InvalidDataException("Oversized release asset.");
                        await dst.WriteAsync(buffer, 0, size, token).ConfigureAwait(false);
                    }
                    if (total == 0) throw new InvalidDataException("Empty release asset.");
                }
            }
        }
    }
}
