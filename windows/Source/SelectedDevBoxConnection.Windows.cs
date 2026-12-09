using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Management;
using System.Runtime.InteropServices;
using System.Security;
using System.Security.Principal;
using System.Text;
using System.Xml;
using Microsoft.Win32.SafeHandles;

namespace ShibaPeek {
    internal static partial class SelectedDevBoxConnection {
        const string DesktopFamily="OpenAI.Codex_2p2nqsd0c76g0";
        const uint LimitedQuery=0x1000, Synchronize=0x100000, TokenQuery=8, WaitTimeout=258;
        [DllImport("kernel32.dll", SetLastError=true)] static extern SafeProcessHandle OpenProcess(uint access,bool inherit,uint pid);
        [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(SafeProcessHandle process,uint milliseconds);
        [DllImport("kernel32.dll")] static extern bool GetProcessTimes(SafeProcessHandle process,out long creation,out long exit,out long kernel,out long user);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern bool QueryFullProcessImageName(SafeProcessHandle process,uint flags,StringBuilder name,ref int length);
        [DllImport("advapi32.dll")] static extern bool OpenProcessToken(SafeProcessHandle process,uint access,out SafeAccessTokenHandle token);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern int GetPackageFamilyName(SafeProcessHandle process,ref uint length,StringBuilder family);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern int GetPackageFullName(SafeProcessHandle process,ref uint length,StringBuilder name);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern int GetPackagePathByFullName(string name,ref uint length,StringBuilder path);
        [DllImport("shell32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern IntPtr CommandLineToArgvW(string commandLine,out int count);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr pointer);

        internal static bool IsActive(string approvedAlias) {
            if (!ValidAlias(approvedAlias) || Environment.OSVersion.Platform!=PlatformID.Win32NT) return false;
            try {
                using (var identity=WindowsIdentity.GetCurrent())
                using (var current=Process.GetCurrentProcess()) {
                    var sid=identity.User;
                    if (sid==null) return false;
                    string scope="SessionId="+current.SessionId.ToString(CultureInfo.InvariantCulture);
                    string ssh=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"System32","OpenSSH","ssh.exe");
                    var candidates=FindProcesses(scope+" AND (Name='Codex.exe' OR Name='ChatGPT.exe')");
                    foreach (var rootId in candidates.Keys) using (var root=OwnedProcess.Open(rootId,sid)) {
                        if (root==null) continue;
                        string package=DesktopPackage(root);
                        if (package==null) continue;
                        // Electron helpers may share the manifest executable name. Start at the main process.
                        uint parentId=candidates[rootId];
                        if (candidates.ContainsKey(parentId)) using (var parent=OwnedProcess.Open(parentId,sid)) {
                            if (parent!=null && parent.Created<=root.Created && SameFile(parent.Image,root.Image)) continue;
                        }
                        string children=scope+" AND ParentProcessId="+Number(rootId);
                        foreach (var childId in FindProcesses(children).Keys) using (var child=OwnedProcess.Open(childId,sid)) {
                            if (child==null || child.Created<root.Created || !root.Alive) continue;
                            if (SameFile(child.Image,ssh)) {
                                if (MatchesSsh(child,children,approvedAlias) && root.Alive && child.Alive) return true;
                            } else if (InPackage(child.Image,package) && HasProcess(children,childId)) {
                                string sshChildren=scope+" AND ParentProcessId="+Number(childId)+" AND Name='ssh.exe'";
                                foreach (var sshId in FindProcesses(sshChildren).Keys) using (var transport=OwnedProcess.Open(sshId,sid)) {
                                    if (transport!=null && transport.Created>=child.Created && SameFile(transport.Image,ssh) && root.Alive && child.Alive &&
                                        MatchesSsh(transport,sshChildren,approvedAlias) && root.Alive && child.Alive && transport.Alive) return true;
                                }
                            }
                        }
                    }
                }
            } catch (Exception e) when (e is ManagementException || e is COMException || e is UnauthorizedAccessException ||
                e is IOException || e is SecurityException || e is System.ComponentModel.Win32Exception || e is XmlException ||
                e is ArgumentException || e is EntryPointNotFoundException || e is TimeoutException) { }
            return false;
        }
        static string Number(uint id) { return id.ToString(CultureInfo.InvariantCulture); }
        static bool SameFile(string a,string b) { return String.Equals(a,b,StringComparison.OrdinalIgnoreCase); }
        static bool InPackage(string image,string package) { return image.StartsWith(package+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase); }
        static ManagementObjectSearcher Query(string columns,string filter) {
            var options=new EnumerationOptions { Rewindable=false,ReturnImmediately=true,Timeout=TimeSpan.FromSeconds(1) };
            return new ManagementObjectSearcher(@"root\CIMV2","SELECT "+columns+" FROM Win32_Process WHERE "+filter,options);
        }
        static Dictionary<uint,uint> FindProcesses(string filter) {
            var ids=new Dictionary<uint,uint>();
            using(var query=Query("ProcessId,ParentProcessId",filter)) using(var rows=query.Get())
                foreach (ManagementObject row in rows) using (row) ids[(uint)row["ProcessId"]]=(uint)row["ParentProcessId"];
            return ids;
        }
        static bool HasProcess(string filter,uint id) { return FindProcesses(filter+" AND ProcessId="+Number(id)).ContainsKey(id); }
        static bool MatchesSsh(OwnedProcess process,string filter,string alias) {
            // Query command lines only after matching the user, session, system image and live parent.
            using(var query=Query("CommandLine",filter+" AND ProcessId="+Number(process.Id))) using(var rows=query.Get())
                foreach (ManagementObject row in rows) using (row) {
                    string value=row["CommandLine"] as string;
                    if (process.Alive && !String.IsNullOrEmpty(value) && MatchesApprovedArguments(alias,SplitWindowsArguments(value))) return true;
                }
            return false;
        }
        internal static string[] SplitWindowsArguments(string text) {
            if (String.IsNullOrEmpty(text) || text.Length>32767) return new string[0];
            int count;var array=CommandLineToArgvW(text,out count);
            if (array==IntPtr.Zero) return new string[0];
            try {
                var result=new string[count];
                for (int i=0;i<count;i++) result[i]=Marshal.PtrToStringUni(Marshal.ReadIntPtr(array,i*IntPtr.Size));
                return result;
            } finally { LocalFree(array); }
        }

        sealed class OwnedProcess : IDisposable {
            internal readonly SafeProcessHandle Handle;
            internal readonly uint Id;
            internal readonly long Created;
            internal readonly string Image;
            internal bool Alive { get { return WaitForSingleObject(Handle,0)==WaitTimeout; } }
            OwnedProcess(SafeProcessHandle handle,uint id,long created,string image) { Handle=handle;Id=id;Created=created;Image=image; }
            internal static OwnedProcess Open(uint id,SecurityIdentifier owner) {
                var handle=OpenProcess(LimitedQuery|Synchronize,false,id);
                try {
                    SafeAccessTokenHandle token;
                    if (handle.IsInvalid || !OpenProcessToken(handle,TokenQuery,out token)) return null;
                    using(token) using(var identity=new WindowsIdentity(token.DangerousGetHandle())) {
                        if (!owner.Equals(identity.User)) return null;
                    }
                    var image=new StringBuilder(32768);int length=image.Capacity;long created,exit,kernel,user;
                    if (!QueryFullProcessImageName(handle,0,image,ref length) || !GetProcessTimes(handle,out created,out exit,out kernel,out user) ||
                        WaitForSingleObject(handle,0)!=WaitTimeout) return null;
                    var result=new OwnedProcess(handle,id,created,image.ToString());
                    handle=null;return result;
                } finally { if (handle!=null) handle.Dispose(); }
            }
            public void Dispose() { Handle.Dispose(); }
        }

        static readonly object manifestLock=new object();
        static string cachedPackage, cachedEntry;
        static string DesktopPackage(OwnedProcess process) {
            uint size=256;var family=new StringBuilder((int)size);
            if (GetPackageFamilyName(process.Handle,ref size,family)!=0 || !SameFile(family.ToString(),DesktopFamily)) return null;
            size=256;var fullName=new StringBuilder((int)size);
            if (GetPackageFullName(process.Handle,ref size,fullName)!=0) return null;
            size=32768;var folder=new StringBuilder((int)size);
            if (GetPackagePathByFullName(fullName.ToString(),ref size,folder)!=0) return null;
            string package=folder.ToString().TrimEnd(Path.DirectorySeparatorChar);
            lock (manifestLock) {
                if (!SameFile(package,cachedPackage)) {
                    string entry=ManifestEntry(package);
                    if (entry==null) return null;
                    cachedPackage=package;cachedEntry=entry;
                }
                return SameFile(process.Image,cachedEntry) ? package : null;
            }
        }
        static string ManifestEntry(string package) {
            var settings=new XmlReaderSettings { DtdProcessing=DtdProcessing.Prohibit,XmlResolver=null,MaxCharactersInDocument=4*1024*1024 };
            using (var reader=XmlReader.Create(Path.Combine(package,"AppxManifest.xml"),settings)) {
                while(reader.Read()) if(reader.NodeType==XmlNodeType.Element && reader.LocalName=="Application" && reader.GetAttribute("Id")=="App") {
                    var executable=reader.GetAttribute("Executable");
                    if(String.IsNullOrEmpty(executable) || Path.IsPathRooted(executable)) return null;
                    string entry=Path.GetFullPath(Path.Combine(package,executable));
                    return InPackage(entry,package) ? entry : null;
                }
            }
            return null;
        }
    }
}
