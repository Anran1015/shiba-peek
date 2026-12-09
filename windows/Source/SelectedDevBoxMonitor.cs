using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace ShibaPeek {
    internal static class SelectedDevBoxMonitor {
        internal static async Task RunAsync(string alias, Func<string,bool> connected,
                Func<string,Action<IReadOnlyList<Entry>,bool>,CancellationToken,Task> observe,
                Action<IReadOnlyList<Entry>,bool> snapshot, TimeSpan interval, CancellationToken stop) {
            CancellationTokenSource session = null;
            Task read = null;
            try {
                while (!stop.IsCancellationRequested) {
                    bool active = connected(alias);
                    if (session != null && (!active || read.IsCompleted)) {
                        session.Cancel();
                        try { await read.ConfigureAwait(false); } catch (OperationCanceledException) when (session.IsCancellationRequested) { }
                        session.Dispose();
                        session = null;
                        if (!stop.IsCancellationRequested) snapshot(new Entry[0], false);
                    }
                    if (active && session == null && !stop.IsCancellationRequested) {
                        session = CancellationTokenSource.CreateLinkedTokenSource(stop);
                        var token = session.Token;
                        read = observe(alias, (rows, ready) => { if (!token.IsCancellationRequested) snapshot(rows, ready); }, token);
                    }
                    await Task.Delay(interval, stop).ConfigureAwait(false);
                }
            } finally {
                if (session != null) {
                    session.Cancel();
                    try { await read.ConfigureAwait(false); } catch (OperationCanceledException) when (session.IsCancellationRequested) { }
                    finally { session.Dispose(); }
                }
            }
        }
    }
}
