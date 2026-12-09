using System;
using System.IO;
using System.Threading.Tasks;
using ShibaPeek;

// Runs the shipped Windows client without loading WPF or touching the user's preferences.
class Program {
    static async Task Main() {
        var root = Environment.GetEnvironmentVariable("SHIBA_USAGE_FIXTURE");
        var address = Environment.GetEnvironmentVariable("SHIBA_USAGE_RECEIVER");
        var midnight = DateTimeOffset.FromUnixTimeSeconds(long.Parse(Environment.GetEnvironmentVariable("SHIBA_USAGE_MIDNIGHT"))).UtcDateTime;
        var now = midnight.AddSeconds(-1);
        var file = Path.Combine(root, "windows.json");
        string coat="black"; int size=120;
        Func<Tuple<string,int>> appearance = () => Tuple.Create(coat,size);
        using (var usage = new UsageTelemetry(file, Environment.GetEnvironmentVariable("SHIBA_USAGE_OFFLINE"), () => now)) {
            usage.Record(UsageAction.Wander);
            await usage.Heartbeat();
            if (File.Exists(file)) throw new Exception("Collected without consent");
            usage.SetEnabled(true);
            usage.Appearance=appearance;
            foreach (var action in new[]{UsageAction.Wander, UsageAction.Fetch, UsageAction.Throw, UsageAction.Solo,
                UsageAction.Nap, UsageAction.Card, UsageAction.AutomaticSolo, UsageAction.AutomaticNap, UsageAction.HoverCard,
                UsageAction.OpenRemote, UsageAction.HeadPat, UsageAction.Rest, UsageAction.Dock, UsageAction.Collapse}) usage.Record(action);
            coat="white"; usage.RecordCoat(coat); coat="golden"; usage.RecordCoat(coat);
            size=150; usage.RecordSize(size);
            usage.RecordSource("copilot"); usage.RecordSource("codex");
            usage.RecordPreview("attention"); usage.RecordPreview("live");
            await usage.Heartbeat();
        }
        using (var usage = new UsageTelemetry(file, address, () => now)) {
            usage.Appearance=appearance;
            await usage.Heartbeat(); // The receiver commits, then the fixture loses the ACK.
            await usage.Heartbeat();
            usage.Record(UsageAction.Nap);
            usage.SetEnabled(false);
            usage.Record(UsageAction.Wander);
            await usage.Heartbeat();
        }
        using (var usage = new UsageTelemetry(file, address, () => now)) {
            usage.Appearance=appearance;
            if (usage.Enabled) throw new Exception("Withdrawal did not survive restart");
            usage.SetEnabled(true);
            await usage.Heartbeat();
            usage.Record(UsageAction.Rest); usage.Record(UsageAction.Wander);
            await usage.Heartbeat();
            using (var idle = new UsageTelemetry(Path.Combine(root, "windows-idle.json"), address, () => now)) {
                idle.Appearance=() => Tuple.Create("black",120);
                idle.SetEnabled(true);
                idle.Record(UsageAction.AutomaticNap);
                await idle.Heartbeat();
            }
            now = midnight.AddSeconds(1);
            await usage.Heartbeat();
            await usage.Heartbeat();
        }
        using (var held = new UsageTelemetry(Path.Combine(root, "windows-held.json"), address.Replace("/v1/daily", "/hold"), () => now)) {
            held.SetEnabled(true);
            var flight = held.Heartbeat();
            var start = Path.Combine(root, "windows.started");
            var deadline = DateTime.UtcNow.AddSeconds(5);
            while (!File.Exists(start) && DateTime.UtcNow < deadline) await Task.Delay(20);
            if (!File.Exists(start)) throw new Exception("No in-flight request");
            held.Record(UsageAction.Card);
            held.SetEnabled(false);
            held.Record(UsageAction.Nap); await held.Heartbeat();
            await flight.WaitAsync(TimeSpan.FromSeconds(2));
            File.WriteAllText(Path.Combine(root, "windows.cancelled"), "");
        }
    }
}
