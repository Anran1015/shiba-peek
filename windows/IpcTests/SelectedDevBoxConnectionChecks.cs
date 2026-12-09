using System;
using System.Linq;

namespace ShibaPeek {
    // Synthetic argv only. Running these checks never searches processes or contacts SSH.
    internal static class SelectedDevBoxConnectionChecks {
        static void Check(bool success,string detail) { if (!success) throw new InvalidOperationException(detail); }
        static bool Match(params string[] args) { return SelectedDevBoxConnection.MatchesApprovedArguments("devbox",args); }
        static string Quote(string word) { return "'"+word.Replace("'","'\\''")+"'"; }
        internal static void Verify() {
            string ssh=@"C:\Windows\System32\OpenSSH\ssh.exe";
            const string proxy="exec codex app-server proxy";
            string remote="sh -c "+Quote("set -e; "+proxy);
            foreach(var bad in new[]{null,""," devbox","devbox\n","user@devbox","-p22","devbox;command",new string('a',254)})
                Check(!SelectedDevBoxConnection.ValidAlias(bad),"Invalid approval alias");
            Check(SelectedDevBoxConnection.ValidAlias("qa-2.DEV_lab"),"Valid SSH alias");
            Check(Match(ssh,"-T","-v","-o","BatchMode=yes","devbox",remote),"Legacy quoted script");
            Check(Match(ssh,"-vT","-oConnectTimeout=12","--","devbox","sh","-c",proxy),"Split shell argv");
            Check(!Match(ssh,"-T","-o","BatchMode=yes","second",remote),"Other host never matches");
            Check(!Match(ssh,"-T","devbox.example","sh","-c",proxy),"Alias matching is exact");
            Check(!Match(ssh,"-T","-o","devbox",remote),"Option value cannot be mistaken for destination");
            Check(!Match(ssh,"-T","-F","other-config","devbox",remote) &&
                !Match(ssh,"-T","-oHostName=unexpected","devbox",remote),"Alternate SSH config or host override does not match");
            Check(!Match(ssh,"devbox",remote) && !Match(ssh,"-G","-T","devbox",remote) && !Match(ssh,"-T","-N","devbox",remote),"Only an actual non-TTY command transport");
            Check(!Match("cmd.exe","-T","devbox",remote) && !Match(ssh,"-T","devbox","python3 -IBu -"),"Other executable and status observer cannot match");
            Check(!Match(ssh,"-T","devbox","sh","-c","echo 'set -e; exec codex app-server proxy'") &&
                !Match(ssh,"-T","devbox","sh","-c","true # ; exec codex app-server proxy") &&
                !Match(ssh,"-T","devbox","sh","-c","echo >exec codex app-server proxy"),"Printed, commented or redirected proxy text does not qualify");
            string bootstrap="CODEX_REMOTE_PAYLOAD=\"$1\"; export CODEX_REMOTE_PAYLOAD; exec /bin/sh -c \"$CODEX_REMOTE_PAYLOAD\"";
            string payload="printf '%b' '\\123'; PATH=\"$PATH\"; export PATH; if [ -S socket ]; then true; fi && exec 'codex' app-server proxy";
            string wrapped="sh -c "+Quote(bootstrap)+" sh "+Quote(payload);
            var forwarded=new[]{ssh,"-T","-v","-o","BatchMode=yes","-o","ServerAliveInterval=15","-o","ServerAliveCountMax=12",
                "-o","ControlMaster=no","-o","ControlPath=none","-o","ExitOnForwardFailure=yes","-R","socket:127.0.0.1:99","devbox",wrapped};
            Check(Match(forwarded),"Codex login-shell payload with its forwarding options");
            Check(!Match(ssh,"-T","devbox","sh","-c","echo "+Quote(bootstrap),"sh",payload) &&
                !Match(ssh,"-T","devbox","sh","-c",bootstrap,"sh","echo "+Quote(proxy)),"Both bootstrap and executed payload must match");
#if NETFRAMEWORK
            if (Environment.OSVersion.Platform==PlatformID.Win32NT) {
                var parsed=SelectedDevBoxConnection.SplitWindowsArguments("\""+ssh+"\" -T devbox \""+remote+"\"");
                Check(parsed.SequenceEqual(new[]{ssh,"-T","devbox",remote}) && Match(parsed),"Native Windows argument decoder with a synthetic command line");
            }
#endif
            Console.WriteLine("Passed selected Dev Box alias, desktop SSH options, proxy payload and rejection tests.");
        }
    }
}
