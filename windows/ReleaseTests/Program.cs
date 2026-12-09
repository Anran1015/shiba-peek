using System;
using System.Collections.Generic;
using System.IO;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

internal static class Program {
    const string Valid = "{\"tag_name\":\"v0.7.11\",\"draft\":false,\"prerelease\":false,\"published_at\":\"2026-12-03T13:20:34Z\",\"html_url\":\"https://example.invalid\",\"assets\":[{\"name\":\"Shiba-Peek-Windows.zip\",\"state\":\"uploaded\",\"size\":1024},{\"name\":\"SHA256SUMS.txt\",\"state\":\"uploaded\",\"size\":128}]}";
    static readonly Version Installed = new Version(0,7,10), Newer = new Version(0,7,11);
    static int checks;
    static void Check(bool value, string message) { if (!value) throw new Exception(message); checks++; }
    static Version Parse(string text) { using (var json = new MemoryStream(Encoding.UTF8.GetBytes(text))) return ReleaseFeed.Parse(json); }
    static async Task Test() {
        Check(Parse(Valid) == Newer, "Valid stable release");
        Check(ReleaseFeed.Page(Newer).AbsoluteUri == "https://github.com/Anran1015/shiba-peek/releases/tag/v0.7.11", "Only the fixed official tag link");
        foreach (var tag in new[]{"0.7.11", "v0.7.11-beta.1", "v0.07.11", "v0.7.11+local", "v0.7.11/../../x", "v2147483648.2.3", "v0.7.11?target=bad"})
            Check(Parse(Valid.Replace("v0.7.11",tag)) == null, "Reject tag " + tag);
        foreach (var data in new[]{"{", "{}", "null", Valid.Replace("\"draft\":false", "\"draft\":true"),
            Valid.Replace("\"prerelease\":false", "\"prerelease\":true"), Valid.Replace("\"draft\":false,", ""),
            Valid.Replace("2026-12-03T13:20:34Z", ""), Valid.Replace("Windows.zip", "Mac.zip"),
            Valid.Replace("uploaded", "starter"), Valid.Replace("1024", "0")}) Check(Parse(data) == null, "Unavailable/malformed release");
        var now = new DateTime(2026,12,4,0,0,0,DateTimeKind.Utc);
        Version remote = Newer;
        int calls = 0;
        Version persisted = null, dismissed = null; DateTime checkedAt = DateTime.MinValue;
        var notices = new List<Version>();
        Func<CancellationToken,Task<Version>> fetch = token => { calls++; return Task.FromResult(remote); };
        Func<ReleaseChecks,bool> save = that => { persisted=that.LastNotified;dismissed=that.LastDismissed;checkedAt=that.LastCheckUtc;return true; };
        using (var monitor=new ReleaseChecks(Installed,checkedAt,persisted,fetch,save,notices.Add)) {
            remote=Installed; await monitor.Check(now); Check(calls==1 && notices.Count==0,"Automatic first check ignores installed release");
            remote=Newer; await monitor.Check(now.AddHours(23)); Check(calls==1,"Daily gate");
            await monitor.Check(now.AddDays(1)); Check(calls==2 && persisted==Newer && monitor.Badge==Newer,"New release sets menu dot");
            using(var restart=new ReleaseChecks(Installed,checkedAt,persisted,fetch,save,notices.Add,dismissed))
                Check(restart.Badge==Newer,"Unread menu dot survives restart");
            monitor.Dismiss(Newer);Check(monitor.Badge==null && monitor.HasNewer,"Viewed release remains available");
        }
        using(var restored=new ReleaseChecks(Installed,checkedAt,persisted,fetch,save,notices.Add,dismissed)) {
            Check(restored.Badge==null && restored.HasNewer,"Read state persists");
            await restored.Check(now.AddDays(1));Check(calls==2,"Restart preserves query time");
            remote=new Version(0,7,9);await restored.Check(now.AddDays(2));Check(notices.Count==1,"Older version is ignored");
            remote=new Version(0,8,0);await restored.Check(now.AddDays(3));Check(notices.Count==2 && restored.Badge==remote,"Next version gets a red dot");
            restored.Dismiss(Newer);Check(restored.Badge==remote,"Stale read cannot clear a newer version");
        }
        var late=new TaskCompletionSource<Version>(); CancellationToken started=default(CancellationToken);
        using(var monitor=new ReleaseChecks(Installed,DateTime.MinValue,null,t=>{started=t;return late.Task;},s=>true,notices.Add)) {
            var pending=monitor.Check(now);monitor.Dispose();Check(started.IsCancellationRequested,"Closing cancels the request");
            late.SetResult(Newer);await pending;Check(monitor.LastNotified==null,"Late result discarded");
        }
        using(var offline=new ReleaseChecks(Installed,DateTime.MinValue,null,t=>Task.FromException<Version>(new HttpRequestException("offline")),s=>true,notices.Add)) {
            await offline.Check(now);Check(offline.Badge==null && offline.UntilNext(now)==TimeSpan.FromDays(1),"Offline failure is silent");
        }
        using(var missing=new ReleaseChecks(null,DateTime.MinValue,null,fetch,save,notices.Add)) {
            int before=calls;await missing.Check(now);Check(calls==before,"Missing installed tag skips checks");
        }
    }
    static int Main(string[] args) { try { Test().GetAwaiter().GetResult(); InstallerChecks.Run(Check,args).GetAwaiter().GetResult();Console.WriteLine(checks+" Windows release and installer checks passed.");return 0; } catch(Exception e) { Console.Error.WriteLine(e);return 1; } }
}
