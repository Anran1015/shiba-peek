using System;
using System.Collections.Generic;
using System.IO;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

internal static class Program {
    const string Valid = "{\"tag_name\":\"v0.7.11\",\"draft\":false,\"prerelease\":false,\"published_at\":\"2026-12-03T13:20:34Z\",\"html_url\":\"https://example.invalid\",\"assets\":[{\"name\":\"Shiba-Peek-Windows.zip\",\"state\":\"uploaded\",\"size\":1024}]}";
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
        bool optedIn = false; Version persisted = null, dismissed = null; DateTime checkedAt = DateTime.MinValue;
        var notices = new List<Version>();
        Func<CancellationToken,Task<Version>> fetch = token => { calls++; return Task.FromResult(remote); };
        Func<ReleaseChecks,bool> save = that => { optedIn=that.Enabled;persisted=that.LastNotified;dismissed=that.LastDismissed;checkedAt=that.LastCheckUtc;return true; };
        using (var monitor=new ReleaseChecks(Installed,false,checkedAt,persisted,fetch,save,notices.Add)) {
            await monitor.Check(now); Check(calls==0 && !optedIn,"Default off, zero HTTP requests");
            remote=Installed; await monitor.SetEnabled(true,now); Check(calls==1 && optedIn && notices.Count==0,"Immediate query, do not announce oneself");
            remote=Newer; await monitor.Check(now.AddHours(23)); Check(calls==1,"Daily gate");
            await monitor.Check(now.AddDays(1)); Check(calls==2 && persisted==Newer && notices.Count==1 && monitor.HasNewer,"Announced once and saved version");
            Check(monitor.Badge==Newer, "Beret star remains until acknowledged");
            using(var restart=new ReleaseChecks(Installed,true,checkedAt,persisted,fetch,save,notices.Add,dismissed))
                Check(restart.Badge==Newer,"Undismissed star survives restart");
            monitor.Dismiss(Newer);
            Check(monitor.Badge==null && monitor.HasNewer && dismissed==Newer,"Click hides only the star and preserves the download link");
            await monitor.SetEnabled(false,now.AddDays(1)); Check(!optedIn && !monitor.HasNewer,"Disable hides link");
            await monitor.SetEnabled(true,now.AddDays(1)); Check(calls==3 && notices.Count==1,"Toggle does not repeat notice");
        }
        using (var restored=new ReleaseChecks(Installed,optedIn,checkedAt,persisted,fetch,save,notices.Add,dismissed)) {
            Check(restored.Badge==null && restored.HasNewer,"Dismissed release stays hidden after restart");
            await restored.Check(now.AddDays(1)); Check(calls==3,"Restart preserves last query time");
            remote=new Version(0,7,9); await restored.Check(now.AddDays(2)); Check(notices.Count==1,"Old product tag does not trigger a Windows 0.1.5 binary");
            remote=new Version(0,8,0); await restored.Check(now.AddDays(3)); Check(notices.Count==2 && persisted==remote && restored.Badge==remote,"Next release gets its own star");
            restored.Dismiss(Newer); Check(restored.Badge==remote,"Stale click cannot dismiss a newer release");
        }
        var late=new TaskCompletionSource<Version>(); CancellationToken started=default(CancellationToken);
        using (var monitor=new ReleaseChecks(Installed,false,DateTime.MinValue,null,t=>{started=t;return late.Task;},s=>true,notices.Add)) {
            var pending=monitor.SetEnabled(true,now);await monitor.SetEnabled(false,now);Check(started.IsCancellationRequested,"Opt-out cancels in-flight request");
            late.SetResult(Newer);await pending;Check(notices.Count==2 && monitor.LastNotified==null,"Late result after opt-out is discarded");
        }
        using (var offline=new ReleaseChecks(Installed,true,DateTime.MinValue,null,t=>Task.FromException<Version>(new HttpRequestException("offline")),s=>true,notices.Add)) {
            await offline.Check(now);Check(notices.Count==2 && offline.LastNotified==null && offline.UntilNext(now)==TimeSpan.FromDays(1),"Offline failure is silent, with no request loop");
        }
        using (var missing=new ReleaseChecks(null,false,DateTime.MinValue,null,fetch,save,notices.Add)) {
            int before=calls;await missing.SetEnabled(true,now);Check(!missing.Enabled && calls==before,"Missing product tag cannot trigger comparisons or a timer loop");
        }
    }
    static int Main() { try { Test().GetAwaiter().GetResult();Console.WriteLine(checks+" Windows release reminder checks passed.");return 0; } catch(Exception e) { Console.Error.WriteLine(e);return 1; } }
}
