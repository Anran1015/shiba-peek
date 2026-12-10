using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Threading;
using System.Threading.Tasks;

namespace ShibaPeek {
    // All entry points and upload continuations run on the pet's dispatcher.
    internal enum UsageAction { Wander, Fetch, Throw, Solo, Nap, Card, AutomaticSolo, AutomaticNap, HoverCard,
        Dock, Rest, Wake, Pet, Tilt, Drag, Hide, Show, Quit, HeadPat, Collapse, TakeBall, KeepSolo,
        OpenCodex, OpenRemote, OpenCopilot, Check, AutoCheck, Update }

    internal sealed class UsageTelemetry : IDisposable {
        [DataContract] sealed class Day {
            [DataMember] public string Key = Guid.NewGuid().ToString("D");
            [DataMember] public int Part;
            [DataMember] public Dictionary<string,int> Counts;
            [DataMember] public string Coat;
            [DataMember] public int Size, Revision;
            [DataMember] public bool Dirty;
        }
        [DataContract] sealed class Store {
            [DataMember] public bool Enabled;
            [DataMember] public Dictionary<string,Day> Days = new Dictionary<string,Day>();
        }
        [DataContract] sealed class Snapshot {
            [DataMember] public string day, key, platform = "windows";
            [DataMember] public int part;
            [DataMember(EmitDefaultValue=false)] public string coat;
            [DataMember(EmitDefaultValue=false)] public int size, revision;
            [DataMember] public Dictionary<string,int> counts;
        }
        static string Name(UsageAction action) {
            switch (action) {
                case UsageAction.AutomaticSolo: return "solo_auto";
                case UsageAction.AutomaticNap: return "nap_auto";
                case UsageAction.HoverCard: return "card_hover";
                case UsageAction.HeadPat: return "head_pat";
                case UsageAction.Collapse: return "card_close";
                case UsageAction.TakeBall: return "take_ball";
                case UsageAction.KeepSolo: return "keep_solo";
                case UsageAction.OpenCodex: return "open_codex";
                case UsageAction.OpenRemote: return "open_remote";
                case UsageAction.OpenCopilot: return "open_copilot";
                case UsageAction.Check: return "update_check";
                case UsageAction.AutoCheck: return "update_check_auto";
                case UsageAction.Update: return "update_handoff";
                default: return action.ToString().ToLowerInvariant();
            }
        }
        static DataContractJsonSerializer Json(Type type) {
            return new DataContractJsonSerializer(type, new DataContractJsonSerializerSettings { UseSimpleDictionaryFormat = true });
        }
        readonly string file;
        readonly Uri endpoint;
        readonly Func<DateTime> utcNow;
        readonly HttpClient http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false }) {
            MaxResponseContentBufferSize = 4096, Timeout = TimeSpan.FromSeconds(10)
        };
        internal Func<Tuple<string,int>> Appearance;
        Store state;
        CancellationTokenSource sending;
        bool unsaved;
        public bool Enabled { get { return state.Enabled; } }

        public static UsageTelemetry Installed() {
            var file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Shiba Peek", "usage.json");
            string address = Environment.GetEnvironmentVariable("SHIBA_TELEMETRY_URL");
            var config = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "telemetry-endpoint.txt");
            if (address == null && File.Exists(config)) {
                try { address = File.ReadAllText(config).Trim(); }
                catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
            var client = new UsageTelemetry(file, address);
            // Maintainer runs opt in explicitly. A normal launch also clears any legacy queue.
            try { client.SetEnabled(Environment.GetEnvironmentVariable("SHIBA_USAGE_STATS") == "1"); }
            catch (IOException) { } catch (UnauthorizedAccessException) { }
            return client;
        }
        internal UsageTelemetry(string file, string address, Func<DateTime> utcNow = null) {
            this.file = file;
            this.utcNow = utcNow ?? (() => DateTime.UtcNow);
            Uri parsed;
            if (Uri.TryCreate(address, UriKind.Absolute, out parsed) && parsed.Host.Length > 0 &&
                parsed.UserInfo.Length == 0 && parsed.Query.Length == 0 && parsed.Fragment.Length == 0 &&
                (parsed.Scheme == "https" || (parsed.Scheme == "http" &&
                (parsed.Host == "localhost" || parsed.Host == "127.0.0.1" || parsed.Host == "[::1]")))) endpoint = parsed;
            try {
                using (var stream = File.OpenRead(file)) state = (Store)Json(typeof(Store)).ReadObject(stream);
            } catch (IOException) { } catch (SerializationException) { } catch (UnauthorizedAccessException) { }
            if (state == null || state.Days == null) state = new Store();
        }
        void Save() {
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            var temp = file + ".tmp";
            using (var stream = File.Create(temp)) {
                Json(typeof(Store)).WriteObject(stream, state);
                stream.Flush(true);
            }
            if (File.Exists(file)) File.Replace(temp, file, null);
            else File.Move(temp, file);
            unsaved = false;
        }
        bool TrySave() {
            if (!unsaved) return true;
            try { Save(); return true; }
            catch (IOException) { return false; } catch (UnauthorizedAccessException) { return false; }
        }
        public void SetEnabled(bool value) {
            if (value == Enabled) return;
            if (sending != null) { sending.Cancel(); sending = null; }
            state.Enabled = value;
            if (!value) {
                foreach (var day in state.Days.Values.Where(d => d.Counts != null)) {
                    day.Counts = null; day.Coat = null; day.Size = day.Revision = 0;
                    day.Dirty = false;
                    day.Part++;
                }
            }
            unsaved = true;
            if (!TrySave()) {
                state.Enabled = false;
                if (!value) { File.Delete(file); File.Delete(file + ".tmp"); }
                else throw new IOException("Could not save usage preference.");
            }
            if (value) Observe(null);
        }
        static string DateKey(DateTime date) { return date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture); }
        void Observe(string name) {
            if (!Enabled) return;
            var now = utcNow();
            string today = DateKey(now), oldest = DateKey(now.AddDays(-29));
            foreach (var key in state.Days.Keys.Where(d => string.CompareOrdinal(d, oldest) < 0).ToArray()) {
                state.Days.Remove(key);
                unsaved = true;
            }
            Day day;
            if (!state.Days.TryGetValue(today, out day)) state.Days[today] = day = new Day();
            if (day.Counts == null) { day.Counts = new Dictionary<string,int>(); day.Dirty = unsaved = true; }
            var current = Appearance?.Invoke();
            if (current != null && (day.Coat != current.Item1 || day.Size != current.Item2)) {
                day.Coat = current.Item1; day.Size = current.Item2; day.Revision++;
                day.Dirty = unsaved = true;
            }
            if (name != null) {
                int count;
                day.Counts.TryGetValue(name, out count);
                day.Counts[name] = count + 1;
                day.Dirty = unsaved = true;
            }
            TrySave();
        }
        public void Record(UsageAction action) { Observe(Name(action)); }
        internal void RecordCoat(string value) { if (value=="black" || value=="golden" || value=="sesame" || value=="white") Observe("coat_"+value); }
        internal void RecordSize(int value) { if (value>=100 && value<=200) Observe("size_"+value.ToString(CultureInfo.InvariantCulture)); }
        internal void RecordSource(string value) { if (value=="off" || value=="codex" || value=="copilot") Observe("source_"+value); }
        internal void RecordLanguage(string value) { if (value=="system" || value=="en" || value=="zh") Observe("language_"+value); }
        internal void RecordPreview(string value) {
            if (new[]{"live","idle","working","attention","complete"}.Contains(value)) Observe("preview_"+value);
        }
        public async Task Heartbeat() {
            if (!Enabled) return;
            Observe(null);
            if (unsaved || sending != null || endpoint == null) return;
            var today = DateKey(utcNow());
            var pending = state.Days.Where(d => d.Value.Dirty && string.CompareOrdinal(d.Key, today) <= 0).OrderBy(d => d.Key).ToArray();
            if (pending.Length == 0) return;
            using (var flight = new CancellationTokenSource()) {
                sending = flight;
                try {
                    foreach (var pair in pending) {
                        if (sending != flight || !Enabled) return;
                        var day = pair.Value;
                        var snapshot = new Snapshot { day = pair.Key, key = day.Key, part = day.Part, coat = day.Coat, size = day.Size, revision = day.Revision,
                            counts = new Dictionary<string,int>(day.Counts) };
                        using (var stream = new MemoryStream()) {
                            Json(typeof(Snapshot)).WriteObject(stream, snapshot);
                            using (var body = new ByteArrayContent(stream.ToArray())) {
                                body.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue("application/json");
                                using (var response = await http.PostAsync(endpoint, body, flight.Token)) {
                                    if ((int)response.StatusCode != 204 || sending != flight) return;
                                }
                            }
                        }
                        if (day.Revision == snapshot.revision && day.Counts.Count == snapshot.counts.Count && snapshot.counts.All(x => day.Counts[x.Key] == x.Value)) {
                            day.Dirty = false; unsaved = true; TrySave();
                        }
                    }
                } catch (HttpRequestException) { } catch (OperationCanceledException) { }
                finally { if (sending == flight) sending = null; }
            }
        }
        public void Dispose() {
            Observe(null); // Capture a new UTC day even if the pet quits before its next minute tick.
            if (sending != null) { sending.Cancel(); sending = null; }
            http.Dispose();
        }
    }
}
