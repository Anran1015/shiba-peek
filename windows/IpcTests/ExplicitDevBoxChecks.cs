using System;
using System.IO;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

internal static class ExplicitDevBoxChecks {
    static void Check(bool ok,string detail) { if (!ok) throw new InvalidOperationException(detail); }
    internal static async Task Run(string mode) {
        const string alias="approved-box.test";
        var start=ExplicitDevBoxApprovals.StartInfo(alias);
        Check(!start.UseShellExecute && start.FileName.EndsWith(Path.Combine("OpenSSH","ssh.exe")) &&
              start.Arguments.EndsWith(" -- "+alias+" codex app-server proxy") && start.Arguments.Contains("StrictHostKeyChecking=yes") &&
              start.Arguments.Contains("BatchMode=yes") && start.Arguments.Contains("ForwardAgent=no") && start.Arguments.Contains("ClearAllForwardings=yes"),"Fixed native OpenSSH transport");
        foreach(var value in new[]{null,"","-F","user@box","host;cmd","host\r\ncmd","box other","dev:22",new string('a',254)}) {
            Check(!ExplicitDevBoxApprovals.ValidAlias(value),"Invalid alias must be rejected");
            try { ExplicitDevBoxApprovals.StartInfo(value);throw new InvalidOperationException("Unsafe alias reached SSH"); } catch (ArgumentException) { }
        }
        int received=0;
        using (var stop=new CancellationTokenSource(15000)) {
            try {
                Action<IReadOnlyList<Entry>,bool> consume=(rows,ready)=>{
                    Check(ready,"Only a complete snapshot signals a connected host");
                    if (mode!="--devbox-ok" && mode!="--proxy-child" && mode!="--fixture-child") throw new InvalidOperationException("Invalid input must never be published");
                    if (++received==1) {
                        var row=rows.Single();
                        Check(row.Id.ToString("D")=="11111111-1111-1111-1111-111111111111" && row.HostId=="remote-ssh-discovered:"+alias &&
                              row.Title=="隔离测试" && row.State==State.Approval,"Publish only identified pending approval");
                    } else {Check(rows.Count==0,"Acknowledged approval disappears on next snapshot");stop.Cancel();}
                };
                if (mode=="--proxy-child" || mode=="--fixture-child" || mode=="--cancel-child") {
                    var info=new ProcessStartInfo {FileName=Environment.GetEnvironmentVariable("SHIBA_FIXTURE_CODEX"),
                        Arguments="app-server proxy --sock " + Environment.GetEnvironmentVariable("SHIBA_FIXTURE_SOCKET"),
                        UseShellExecute=false,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true};
                    if (mode!="--proxy-child") {
                        info.FileName=Environment.GetEnvironmentVariable("SHIBA_FIXTURE_PYTHON");
                        info.Arguments="-B -u \"" + Environment.GetEnvironmentVariable("SHIBA_FIXTURE_SCRIPT") + "\" " + mode;
                    }
                    var previousEncoding = Console.InputEncoding;
                    using (var process=ExplicitDevBoxApprovals.StartProxy(info)) {
                        Check(Console.InputEncoding.CodePage==previousEncoding.CodePage &&
                              Console.InputEncoding.GetPreamble().SequenceEqual(previousEncoding.GetPreamble()),
                              "Starting the binary proxy preserves the console encoding");
                        if(mode=="--cancel-child") stop.CancelAfter(600);
                        try { await ExplicitDevBoxApprovals.ObserveProcess(alias,process,consume,stop.Token); }
                        catch(Exception ex) when(mode=="--cancel-child" && stop.IsCancellationRequested &&
                            (ex is IOException || ex is InvalidDataException || ex is OperationCanceledException)) { }
                        Check(process.WaitForExit(1500),"Cancelling the observer terminates the child");
                    }
                } else await ExplicitDevBoxApprovals.ObserveAsync(alias,Console.OpenStandardInput(),Console.OpenStandardOutput(),consume,()=>{},stop.Token);
            } catch(OperationCanceledException) when(stop.IsCancellationRequested) { }
            catch(InvalidDataException) when(mode=="--devbox-rejected") { return; }
        }
        Check(received==(mode=="--cancel-child"?0:2),"Expected number of successful snapshots");
    }
}
