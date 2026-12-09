using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Threading;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        readonly CodexStreamProjection codexProjection = new CodexStreamProjection();
        Activity codexDisk = new Activity();
        readonly string codexPipeName;
        readonly BrokerRemoteApprovals brokerApprovals = new BrokerRemoteApprovals();
        CancellationTokenSource selectedConnection;
        IReadOnlyList<Entry> remoteApprovals = new Entry[0];
        bool remoteReady;
        Guid[] codexTargets = new Guid[0];
        CancellationTokenSource codexConnection;
        CodexDiskWatcher codexFiles;
        bool desktopStreamReady, refreshAfterRead;

        void WatchCodexFiles() {
            if (taskSource != TaskSource.Codex || closed) return;
            if (codexFiles == null) {
                int generation = statusGeneration;
                codexFiles = new CodexDiskWatcher(home, () => {
                    if (Dispatcher.HasShutdownStarted) return;
                    Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() => {
                        if (closed || generation != statusGeneration) return;
                        if (polling) refreshAfterRead = true;
                        else Refresh();
                    }));
                });
            }
            codexFiles.EnsureWatching();
        }

        void OnCodexDiskRead(Activity snapshot) {
            codexDisk = snapshot;
            var active = snapshot.Entries.Where(row => row.State != State.Done).Select(row => row.Id).Distinct().ToArray();
            Volatile.Write(ref codexTargets, active);
            PublishCodexStatus();
            if (codexPipeName != null && codexConnection == null) StartCodexStream();
            StartSelectedDevBox();
        }

        async void StartCodexStream() {
            var lifetime = new CancellationTokenSource();
            codexConnection = lifetime;
            var token = lifetime.Token;
            try {
                var stream = new CodexDesktopStream(codexPipeName, () => Volatile.Read(ref codexTargets), ready =>
                    Dispatcher.Invoke(() => {
                        if (closed || codexConnection != lifetime || desktopStreamReady == ready) return;
                        desktopStreamReady = ready;
                        if (!ready) { codexProjection.Reset(); brokerApprovals.Reset(); }
                        PublishCodexStatus();
                    }, DispatcherPriority.Background, token), (method, parameters) =>
                    Dispatcher.Invoke(() => {
                        if (closed || codexConnection != lifetime || !desktopStreamReady) return false;
                        if (!codexProjection.Apply(method, parameters)) return false;
                        PublishCodexStatus();
                        return true;
                    }, DispatcherPriority.Background, token), (method, parameters) =>
                    Dispatcher.Invoke(() => {
                        if (closed || codexConnection != lifetime || !desktopStreamReady) return;
                        brokerApprovals.Apply(method, parameters);
                        PublishCodexStatus();
                    }, DispatcherPriority.Background, token));
                await stream.RunAsync(token);
            } catch (OperationCanceledException) when (token.IsCancellationRequested || Dispatcher.HasShutdownStarted) {
            } finally {
                lifetime.Dispose();
            }
        }

        void OnRemoteApprovals(IReadOnlyList<Entry> rows, bool ready) {
            if (remoteReady && !ready && selectedDevBox != null) brokerApprovals.ForgetHost("remote-ssh-discovered:" + selectedDevBox);
            remoteApprovals = rows;
            remoteReady = ready;
            PublishCodexStatus();
        }

        void PublishCodexStatus() {
            var local = desktopStreamReady ? codexProjection.Merge(codexDisk) : codexDisk;
            var passive = brokerApprovals.Rows();
            var selected = "remote-ssh-discovered:" + selectedDevBox;
            var combined = passive.Where(row => !remoteReady || row.HostId != selected).Concat(remoteApprovals);
            ApplyStatusSnapshot(remoteReady || passive.Count > 0 || remoteApprovals.Count > 0 ? local.WithRemoteApprovals(combined, remoteReady) : local);
        }

        void StopCodexNotifications() {
            var connection = codexConnection;
            codexConnection = null;
            if (connection != null) connection.Cancel();
            if (codexFiles != null) { codexFiles.Dispose(); codexFiles = null; }
            StopSelectedDevBox();
            codexProjection.Reset();
            brokerApprovals.Reset();
            desktopStreamReady = refreshAfterRead = false;
            codexDisk = new Activity();
            Volatile.Write(ref codexTargets, new Guid[0]);
        }
    }
}
