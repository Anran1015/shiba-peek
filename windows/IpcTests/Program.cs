using System;
using System.Threading.Tasks;
using ShibaPeek;

internal static class Program {
    static int Main(string[] args) {
        try {
            if (args.Length==1) { ExplicitDevBoxChecks.Run(args[0]).GetAwaiter().GetResult(); return 0; }
            DiskWatcherChecks.Verify();
            ProjectionChecks.Verify();
            RemoteActivityChecks.Verify();
            SelectedDevBoxConnectionChecks.Verify();
            var checks = CheckPipeAsync();
            if (Task.WhenAny(checks, Task.Delay(TimeSpan.FromSeconds(45))).GetAwaiter().GetResult() != checks)
                throw new TimeoutException("Local Codex IPC tests did not finish in 45 seconds.");
            checks.GetAwaiter().GetResult();
            Console.WriteLine("Passed Codex projection, pipe transport and wire-to-activity tests.");
            return 0;
        } catch (Exception error) {
            Console.Error.WriteLine(error);
            return 1;
        }
    }

    static async Task CheckPipeAsync() {
        await SelectedMonitorChecks.Run();
        await TransportChecks.Run();
        await BrokerRemoteChecks.Run();
        await WireProjectionChecks.Run();
    }
}
