using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace ShibaPeek {
    // The official proxy passes bytes to the daemon's WebSocket control socket; stdio is a pair of one-way streams.
    internal sealed class DevBoxProxyStream : Stream {
        readonly Stream input,output;
        internal DevBoxProxyStream(Stream input,Stream output) { this.input=input; this.output=output; }
        internal async Task<WebSocket> OpenAsync(CancellationToken token) {
            var nonce=new byte[16];
            using (var rng=RandomNumberGenerator.Create()) rng.GetBytes(nonce);
            string key=Convert.ToBase64String(nonce);
            var request=Encoding.ASCII.GetBytes("GET / HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: "+key+"\r\n\r\n");
            await WriteAsync(request,0,request.Length,token).ConfigureAwait(false);
            var header=new byte[8192];
            int count=0;
            while (count<header.Length) {
                if(await ReadAsync(header,count,1,token).ConfigureAwait(false)==0) throw new EndOfStreamException();
                if(++count>=4 && header[count-4]==13 && header[count-3]==10 && header[count-2]==13 && header[count-1]==10) break;
            }
            var lines=Encoding.ASCII.GetString(header,0,count).Split(new[]{"\r\n"},StringSplitOptions.None);
            var status=lines[0].Split(' ');
            if(count==header.Length || status.Length<2 || status[0]!="HTTP/1.1" || status[1]!="101") throw new InvalidDataException("App-server WebSocket upgrade unavailable");
            var values=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
            foreach(var line in lines.Skip(1).Where(l=>l.Length>0)) {
                int colon=line.IndexOf(':');
                if(colon<1) throw new InvalidDataException();
                string name=line.Substring(0,colon);
                if(values.ContainsKey(name)) throw new InvalidDataException();
                values[name]=line.Substring(colon+1).Trim();
            }
            string expected,accept,upgrade,connection;
            using (var sha=SHA1.Create()) expected=Convert.ToBase64String(sha.ComputeHash(Encoding.ASCII.GetBytes(key+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11")));
            if(!values.TryGetValue("Sec-WebSocket-Accept",out accept) || accept!=expected ||
               !values.TryGetValue("Upgrade",out upgrade) || !string.Equals(upgrade,"websocket",StringComparison.OrdinalIgnoreCase) ||
               !values.TryGetValue("Connection",out connection) || !connection.Split(',').Any(v=>string.Equals(v.Trim(),"upgrade",StringComparison.OrdinalIgnoreCase))) throw new InvalidDataException();
#if NETCOREAPP
            return WebSocket.CreateFromStream(this,false,null,Timeout.InfiniteTimeSpan);
#else
            return WebSocket.CreateClientWebSocket(this,null,8192,8192,Timeout.InfiniteTimeSpan,false,WebSocket.CreateClientBuffer(8192,8192));
#endif
        }
        public override bool CanRead=>true;
        public override bool CanWrite=>true;
        public override bool CanSeek=>false;
        public override long Length=>throw new NotSupportedException();
        public override long Position {get=>throw new NotSupportedException();set=>throw new NotSupportedException();}
        public override long Seek(long offset,SeekOrigin origin) {throw new NotSupportedException();}
        public override void SetLength(long value) {throw new NotSupportedException();}
        public override void Flush() {output.Flush();}
        public override Task FlushAsync(CancellationToken token) => output.FlushAsync(token);
        public override int Read(byte[] buffer,int offset,int count) => input.Read(buffer,offset,count);
        public override void Write(byte[] buffer,int offset,int count) { output.Write(buffer,offset,count); output.Flush(); }
        public override Task<int> ReadAsync(byte[] buffer,int offset,int count,CancellationToken token) => input.ReadAsync(buffer,offset,count,token);
        // Process.StandardInput.BaseStream is a buffered FileStream on .NET Framework.
        public override async Task WriteAsync(byte[] buffer,int offset,int count,CancellationToken token) {
            await output.WriteAsync(buffer,offset,count,token).ConfigureAwait(false);
            await output.FlushAsync(token).ConfigureAwait(false);
        }
    }
}
