using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

internal static class InstallerChecks {
    static readonly Version V = new Version(2, 1, 0);
    sealed class Handler : HttpMessageHandler {
        readonly Func<HttpRequestMessage,HttpResponseMessage> respond;
        internal Handler(Func<HttpRequestMessage,HttpResponseMessage> respond) { this.respond = respond; }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage req, CancellationToken token) { return Task.FromResult(respond(req)); }
    }
    static HttpResponseMessage Reply(HttpStatusCode code, string location = null) {
        var r = new HttpResponseMessage(code) { Content = new StringContent("test") };
        if (location != null) r.Headers.Location = new Uri(location);
        return r;
    }
    static string Hash(byte[] bytes) {
        using (var h = SHA256.Create()) return BitConverter.ToString(h.ComputeHash(bytes)).Replace("-", "");
    }
    static void ExpectFailure(Action run, string message, Action<bool,string> check) {
        try { run(); } catch (IOException) { check(true, message); return; } catch (InvalidDataException) { check(true,message); return; }
        check(false, message);
    }
    static MemoryStream Zip(string extra = null, int attr = 0) {
        var mem = new MemoryStream();
        using (var zip = new ZipArchive(mem,ZipArchiveMode.Create,true)) {
            var files = new List<string> {"Shiba Peek/ShibaPeek.exe", "Shiba Peek/Games/shiba-fetch.html", "Shiba Peek/Games/desktop-fetch.js",
                "Shiba Peek/Microsoft.Web.WebView2.Wpf.dll", "Shiba Peek/Microsoft.Web.WebView2.Core.dll", "Shiba Peek/Heads/rest.png"};
            if (extra != null) files.Add(extra);
            foreach (var name in files) {
                var f = zip.CreateEntry(name); if (name == extra) f.ExternalAttributes = attr;
                using (var w = new StreamWriter(f.Open())) w.Write("new-" + name);
            }
        }
        mem.Position = 0; return mem;
    }
    internal static async Task Run(Action<bool,string> check, string[] args) {
        var feed = new TaskCompletionSource<Version>(); int count = 0;
        using (var m = new ReleaseChecks(new Version(1,0,0),DateTime.MinValue,null,t=>{count++;return feed.Task;},s=>true,v=>{})) {
            var background = m.Check(DateTime.UtcNow); var click = m.Check(DateTime.UtcNow,true);
            check(ReferenceEquals(background,click) && count == 1,"Manual query joins in-flight automatic check");
            feed.SetResult(V);check(await click == CheckResult.Available,"Manual query can present available version");
            await m.Check(DateTime.UtcNow,true);check(count == 2,"Manual check bypasses daily limit");
        }
        string release = ReleaseFeed.Page(V).AbsoluteUri;
        foreach (var value in new[] { release + "-rc.1", release + "?q=1", release.Replace("Anran1015", "other"), release.Replace("https:","http:"), release + "/asset" })
            check(ReleaseAssets.OfficialTag(new Uri(value)) == null,"Unexpected public redirect rejected");
        foreach (var value in new[] {"http://release-assets.githubusercontent.com/github-production-release-asset/a", "https://release-assets.githubusercontent.com.evil.example/github-production-release-asset/a", "https://objects.githubusercontent.com/other", "https://who@release-assets.githubusercontent.com/github-production-release-asset/a"})
            check(!ReleaseAssets.IsDelivery(new Uri(value)),"Untrusted CDN rejected");
        var requests = new List<string>();
        using (var client = new HttpClient(new Handler(req => {
            check(req.Method == HttpMethod.Head,"Fallback uses anonymous HEAD");
            var uri = req.RequestUri; requests.Add(uri.AbsoluteUri);
            if (uri.AbsolutePath.EndsWith("/latest")) return Reply(HttpStatusCode.Redirect,release);
            if (uri.Host == "github.com") return Reply(HttpStatusCode.Redirect,"https://release-assets.githubusercontent.com/github-production-release-asset/42?token=sample");
            return Reply(HttpStatusCode.OK);
        }))) check(await ReleaseAssets.Fallback(client,CancellationToken.None) == V && requests.Count == 5 && requests.Contains(ReleaseAssets.Asset(V,ReleaseFeed.Checksums).AbsoluteUri),"Public fallback validates official tag, ZIP and checksum delivery");
        using (var client = new HttpClient(new Handler(req => Reply(HttpStatusCode.Redirect,"https://invalid.example/download")))) {
            bool refused = false; try { using (await ReleaseAssets.Open(client,HttpMethod.Get,V,ReleaseFeed.WindowsZip,CancellationToken.None)) {} } catch (HttpRequestException) {refused = true;}
            check(refused,"Foreign asset redirect refused before download");
        }
        var root = Path.Combine(Path.GetTempPath(),"ShibaPeekUpdateTest-" + Guid.NewGuid().ToString("N")); Directory.CreateDirectory(root);
        try {
            using (var valid = Zip()) {
                string hash = Hash(valid.ToArray()) + "  " + ReleaseFeed.WindowsZip;
                ReleasePackage.VerifyHash(valid, hash + "\r\n"); check(valid.Position == 0,"Checksummed archive rewound for extraction");
                foreach (var invalid in new[]{"", hash + "\n" + hash, new string('0',64) + " *" + ReleaseFeed.WindowsZip, hash.Replace("Windows.zip", "Mac.zip")})
                    ExpectFailure(()=>{valid.Position=0;ReleasePackage.VerifyHash(valid,invalid);},"Malformed/incorrect checksum refused",check);
                valid.Position=0;
                string target=Path.Combine(root,"app"), fresh=Path.Combine(root,"fresh"), backup=Path.Combine(root,"backup");
                var names=ReleasePackage.Extract(valid,fresh); Directory.CreateDirectory(Path.Combine(target,"Heads"));
                File.WriteAllText(Path.Combine(target,"ShibaPeek.exe"),"original"); File.WriteAllText(Path.Combine(target,"settings.json"),"mine");
                File.WriteAllText(Path.Combine(target,"Heads/rest.png.lzms"),"older packed sprite");
                ExpectFailure(()=>ReleasePackage.Apply(target,fresh,backup,names,()=>{throw new IOException("Failed launch");}),"Failed startup rolls back",check);
                check(File.ReadAllText(Path.Combine(target,"ShibaPeek.exe")) == "original" && File.ReadAllText(Path.Combine(target,"Heads/rest.png.lzms")) == "older packed sprite" && !File.Exists(Path.Combine(target,"Heads/rest.png")),"Previous binary and preferred packed sprite restored, new files removed");
                valid.Position=0; string fresh2=Path.Combine(root,"fresh2");names=ReleasePackage.Extract(valid,fresh2);
                ReleasePackage.Apply(target,fresh2,Path.Combine(root,"backup2"),names,()=>{});
                check(File.ReadAllText(Path.Combine(target,"settings.json")) == "mine" && !File.Exists(Path.Combine(target,"Heads/rest.png.lzms")) && File.ReadAllText(Path.Combine(target,"ShibaPeek.exe")).StartsWith("new-"),"New binary installed, stale sprite replaced, custom file preserved");
            }
            foreach(var bad in new[]{"../escape", "Shiba Peek/Heads/../escape", "Shiba Peek/Heads/a.png:stream", "Shiba Peek/Heads/NUL.png", "Shiba Peek/Heads/rest.png", "Shiba Peek/Heads/REST.png", "Shiba Peek/unknown.dll", "Shiba Peek/Heads/ab\\cd.png", "Shiba Peek/C:/escape"})
                using(var hostile=Zip(bad)) ExpectFailure(()=>ReleasePackage.Extract(hostile,Path.Combine(root,Guid.NewGuid().ToString("N"))),"Unsafe archive member rejected",check);
            using(var linked=Zip("Shiba Peek/Heads/link.png",unchecked((int)0xA0000000))) ExpectFailure(()=>ReleasePackage.Extract(linked,Path.Combine(root,"linked")),"Archive symlink rejected",check);
            foreach(var installed in new[]{V,new Version(2,1,1)}) ExpectFailure(()=>ReleasePackage.RequireUpgrade(installed,V,V),"Same-version/downgrade rejected",check);
            ExpectFailure(()=>ReleasePackage.RequireUpgrade(new Version(1,0,0),V,new Version(2,0,0)),"Tag and executable product version must match",check);
            if (args.Length == 3) {
                using (var archived = File.OpenRead(args[0])) {
                    ReleasePackage.VerifyHash(archived,File.ReadAllText(args[1]));
                    string outDir=Path.Combine(root,"published-fixture");ReleasePackage.Extract(archived,outDir);
                    check(ReleasePackage.VersionOf(Path.Combine(outDir,"ShibaPeek.exe")) == Version.Parse(args[2]),"Historical official ZIP, checksum, layout and executable identity verified offline");
                }
            }
        } finally {Directory.Delete(root,true);}
    }
}
