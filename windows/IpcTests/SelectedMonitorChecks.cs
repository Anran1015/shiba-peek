using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

internal static class SelectedMonitorChecks {
    internal static async Task Run() {
        var online = 0;
        int starts = 0, stops = 0;
        var ready = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var gone = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var checkedHost = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        using (var lifetime = new CancellationTokenSource()) {
            var run = SelectedDevBoxMonitor.RunAsync("test-alias", alias => {
                if (alias != "test-alias") throw new Exception("Unexpected alias");
                checkedHost.TrySetResult(true);
                return Volatile.Read(ref online) != 0;
            }, async (alias, publish, token) => {
                Interlocked.Increment(ref starts);
                publish(new List<Entry> {new Entry { Id=Guid.NewGuid(), State=State.Approval }},true);
                try { await Task.Delay(Timeout.Infinite,token); }
                finally { Interlocked.Increment(ref stops); }
            }, (rows, connected) => {
                if (connected && rows.Count==1) ready.TrySetResult(true);
                if (!connected && rows.Count==0) gone.TrySetResult(true);
            }, TimeSpan.FromMilliseconds(20),lifetime.Token);
            try {
                await checkedHost.Task;
                if (Volatile.Read(ref starts)!=0) throw new Exception("Observer opened before Codex connected");
                Volatile.Write(ref online,1);
                await ready.Task;
                Volatile.Write(ref online,0);
                await gone.Task;
                if (Volatile.Read(ref starts)!=1 || Volatile.Read(ref stops)!=1) throw new Exception("Disconnect did not release this observer");
            } finally {
                lifetime.Cancel();
                try { await run; } catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
            }
        }
        Console.WriteLine("Passed selected Dev Box observer lifecycle with an isolated connection fixture.");
    }
}
