using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Threading;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        const string DevBoxPreference = "codexApprovalSshAlias";
        readonly string selectedDevBox;

        void StartSelectedDevBox() {
            if (closed || !IsLoaded || taskSource != TaskSource.Codex || selectedConnection != null || !ExplicitDevBoxApprovals.ValidAlias(selectedDevBox)) return;
            var lifetime = new CancellationTokenSource();
            selectedConnection = lifetime;
            MonitorSelectedDevBox(selectedDevBox, lifetime);
        }
        async void MonitorSelectedDevBox(string alias, CancellationTokenSource lifetime) {
            var token = lifetime.Token;
            try {
                await Task.Run(() => SelectedDevBoxMonitor.RunAsync(alias, SelectedDevBoxConnection.IsActive,
                    ExplicitDevBoxApprovals.RunAsync, (rows, ready) => Dispatcher.Invoke(() => {
                        if (selectedConnection == lifetime && !closed) OnRemoteApprovals(rows, ready);
                    }, DispatcherPriority.Background, token), TimeSpan.FromSeconds(3), token), token);
            } catch (OperationCanceledException) when (token.IsCancellationRequested || Dispatcher.HasShutdownStarted) {
            } finally { lifetime.Dispose(); }
        }
        void StopSelectedDevBox() {
            var connection = selectedConnection;
            selectedConnection = null;
            if (connection != null) connection.Cancel();
            if (selectedDevBox != null) brokerApprovals.ForgetHost("remote-ssh-discovered:" + selectedDevBox);
            remoteApprovals = new Entry[0];
            remoteReady = false;
        }
    }

}
