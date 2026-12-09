using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace ShibaPeek {
    internal static partial class SelectedDevBoxConnection {
        static readonly Regex Alias = new Regex(@"\A[A-Za-z0-9][A-Za-z0-9._-]{0,252}\z", RegexOptions.CultureInvariant);
        internal static bool ValidAlias(string alias) { return alias!=null && Alias.IsMatch(alias); }

        internal static bool MatchesApprovedArguments(string approvedAlias,IList<string> args) {
            if (!ValidAlias(approvedAlias) || args==null || args.Count<4) return false;
            string exe=args[0] ?? "";
            int slash=exe.LastIndexOfAny(new[]{'/','\\'});
            exe=exe.Substring(slash+1);
            if (!String.Equals(exe,"ssh.exe",StringComparison.OrdinalIgnoreCase) && !String.Equals(exe,"ssh",StringComparison.OrdinalIgnoreCase)) return false;
            bool noTty=false;
            int index=1;
            for (;index<args.Count;index++) {
                string option=args[index];
                if (option=="--") { index++;break; }
                if (String.IsNullOrEmpty(option) || option[0]!='-') break;
                if (option.Length<2) return false;
                for (int n=1;n<option.Length;n++) {
                    char flag=option[n];
                    if (flag=='T') { noTty=true;continue; }
                    if ("46AaCqvxXy".IndexOf(flag)>=0) continue;
                    // The desktop passes -o for keepalives/auth and may request a reverse forward.
                    // Consume option values before considering any token as the selected alias.
                    if ("oR".IndexOf(flag)<0) return false;
                    string arg=n+1<option.Length ? option.Substring(n+1) : (++index<args.Count ? args[index] : null);
                    if (String.IsNullOrEmpty(arg) || (flag=='o' && !DesktopOption(arg))) return false;
                    break;
                }
            }
            if (!noTty || index>=args.Count || !String.Equals(approvedAlias,args[index],StringComparison.Ordinal)) return false;
            index++;
            if (index==args.Count) return false;
            List<string> launch;
            if (index+1==args.Count) launch=ShellTokens(args[index]);
            else launch=args.Skip(index).ToList();
            if (launch==null) return false;
            if (launch.SequenceEqual(new[]{"codex","app-server","proxy"})) return true;
            if (launch.Count<3 || (launch[0]!="sh" && launch[0]!="/bin/sh") || launch[1]!="-c") return false;
            if (launch.Count==3) return EndsInProxy(launch[2]);
            // Current Codex uses a login-shell wrapper, passing the actual payload as $1.
            // Only inspect that argument when the wrapper exports it and invokes the remote shell.
            if (launch.Count!=5 || launch[3]!="sh" || !launch[2].Contains("exec /bin/sh -c")) return false;
            var bootstrap=ShellTokens(launch[2]);
            if (bootstrap==null) return false;
            bool assigned=false, exported=false;
            for (int i=0;i<bootstrap.Count;i++) {
                if (i>0 && bootstrap[i-1]!=null) continue;
                if (bootstrap[i]=="CODEX_REMOTE_PAYLOAD=$1") assigned=true;
                if (bootstrap[i]=="export" && i+1<bootstrap.Count && bootstrap[i+1]=="CODEX_REMOTE_PAYLOAD") exported=true;
            }
            return assigned && exported && EndsInProxy(launch[4]);
        }
        static bool DesktopOption(string option) {
            int split=option.IndexOfAny(new[]{'=',' ','\t'});
            if (split<=0) return false;
            switch(option.Substring(0,split).ToLowerInvariant()) {
                case "batchmode": case "connecttimeout": case "serveraliveinterval": case "serveralivecountmax":
                case "exitonforwardfailure": return true;
                case "controlmaster": return String.Equals(option.Substring(split+1).Trim(),"no",StringComparison.OrdinalIgnoreCase);
                case "controlpath": return String.Equals(option.Substring(split+1).Trim(),"none",StringComparison.OrdinalIgnoreCase);
                default: return false;
            }
        }
        static bool EndsInProxy(string script) {
            var words=ShellTokens(script);
            if (words==null) return false;
            int n=words.Count;
            while (n>0 && words[n-1]==null) n--;
            return n>=4 && words[n-4]=="exec" && words[n-3]=="codex" && words[n-2]=="app-server" && words[n-1]=="proxy" &&
                (n==4 || words[n-5]==null);
        }
        // Decode shell words without evaluating substitutions or commands. Null marks an
        // unquoted command boundary; quoted semicolons and comments cannot start a match.
        static List<string> ShellTokens(string input) {
            if (input==null || input.Length>32767) return null;
            var words=new List<string>();var word=new StringBuilder();
            char quote='\0';bool started=false;
            for(int i=0;i<input.Length;i++) {
                char c=input[i];
                if (c=='\\' && quote!='\'') {
                    if (++i>=input.Length) return null;
                    char next=input[i];
                    if (quote=='"' && "$\"\\\n\u0060".IndexOf(next)<0) word.Append('\\');
                    if (next!='\n') { word.Append(next);started=true; }
                } else if (quote!='\0') {
                    if (c==quote) quote='\0'; else word.Append(c);
                } else if (c=='\'' || c=='"') { quote=c;started=true; }
                else if (c=='#' && !started) { int newline=input.IndexOf('\n',i);i=newline<0 ? input.Length : newline-1; }
                else if (Char.IsWhiteSpace(c) || ";&|()<>".IndexOf(c)>=0) {
                    if (started) { words.Add(word.ToString());word.Clear();started=false; }
                    if (c==';' || c=='\n') words.Add(null);
                    else if (c=='&' && i+1<input.Length && input[i+1]=='&') { words.Add(null);i++; }
                    else if ("&|()<>".IndexOf(c)>=0) words.Add("\0");
                } else { word.Append(c);started=true; }
            }
            if (quote!='\0') return null;
            if (started) words.Add(word.ToString());
            return words;
        }
    }
}
