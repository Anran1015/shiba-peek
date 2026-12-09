using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;

namespace ShibaPeek {
    [DataContract]
    internal sealed class CompletionTurn {
        [DataMember(EmitDefaultValue=false)] public string Id;
        [DataMember] public long Ordinal;
        [DataMember(EmitDefaultValue=false)] public long EndedMs;

        bool Unidentified { get { return Id==null && Ordinal<0 && EndedMs==0; } }

        internal bool Matches(CompletionTurn other) {
            if (other == null) return false;
            if (Unidentified && other.Unidentified) return true;
            if (Id != null && other.Id != null) return Id == other.Id;
            if (Ordinal >= 0 && other.Ordinal >= 0) return Ordinal == other.Ordinal;
            return EndedMs > 0 && EndedMs == other.EndedMs;
        }

        internal bool IsAfter(CompletionTurn previous) {
            if (previous == null) return true;
            if (previous.Unidentified) return !Unidentified;
            if (Id != null && Id == previous.Id) return false;
            // A stable turn ID prevents a later projection timestamp from replaying the same turn.
            // Old projections have no ID, but the per-chat rollout ordinal still orders turns.
            if (Ordinal >= 0 && previous.Ordinal >= 0) {
                if (Ordinal != previous.Ordinal) return Ordinal > previous.Ordinal;
                if (Id == null || previous.Id == null) return false;
            }
            if (EndedMs != previous.EndedMs) return EndedMs > previous.EndedMs;
            return Id != null && previous.Id != null && Id != previous.Id;
        }
    }

    internal sealed class CompletionSample {
        public string Title;
        public CompletionTurn Turn;
        public bool CurrentUnread, AwaitingAnswer;
    }

    // Owned by the UI dispatcher. Reading Codex in the background has no side effects on the ledger.
    [DataContract]
    internal sealed class CompletionLedger {
        [DataContract] sealed class Record {
            [DataMember(EmitDefaultValue=false)] public CompletionTurn Seen;
            [DataMember(EmitDefaultValue=false)] public string PendingTitle;
            [DataMember(EmitDefaultValue=false)] public CompletionTurn Pending;
        }
        [DataMember] long sinceMs;
        [DataMember] Dictionary<string,Record> chats = new Dictionary<string,Record>();
        internal int PendingCount { get { return chats.Values.Count(r => r.PendingTitle != null); } }

        internal bool Observe(Activity snapshot, long nowMs) {
            if (!snapshot.Connected) return false;
            bool first = sinceMs == 0, changed = first;
            if (first) sinceMs = nowMs;
            foreach (var pair in snapshot.CompletionSamples) {
                string key = pair.Key.ToString("D");
                var sample = pair.Value;
                Record record;
                bool known = chats.TryGetValue(key, out record);
                if (!known) { record = new Record(); chats.Add(key, record); changed = true; }
                if (sample.Turn != null && sample.Turn.IsAfter(record.Seen)) {
                    // A chat first encountered later may have an old read completion (e.g. entered
                    // the catalog's top 500). Timestamps distinguish it from a new unseen success.
                    bool notify = sample.CurrentUnread || (!first && (known || sample.Turn.EndedMs >= sinceMs));
                    // Older saved ledgers used Seen as both the watermark and the pending token.
                    if (record.PendingTitle!=null && record.Pending==null) record.Pending=record.Seen;
                    record.Seen = sample.Turn;
                    // A turn that ends by asking a question is not a finished task. Remember its
                    // identity so a later loss of the question projection cannot turn it green.
                    if (notify && !sample.AwaitingAnswer) { record.PendingTitle = sample.Title; record.Pending=sample.Turn; }
                    changed = true;
                }
                if (record.PendingTitle != null && record.PendingTitle != sample.Title) {
                    record.PendingTitle = sample.Title;
                    changed = true;
                }
            }
            return changed;
        }

        internal Activity Display(Activity source) {
            var current=source.Entries.Where(e=>e.State!=State.Done);
            var pending=chats.Where(p=>p.Value.PendingTitle!=null).Select(p=>new Entry {
                Id=Guid.Parse(p.Key), Title=p.Value.PendingTitle, State=State.Done, Completion=p.Value.Pending??p.Value.Seen
            });
            return Merge(source.Connected,current,pending);
        }
        internal static Activity ForOpenCard(Activity current,IEnumerable<Entry> alreadyShown) {
            return Merge(current.Connected,current.Entries,alreadyShown);
        }
        static Activity Merge(bool connected,IEnumerable<Entry> current,IEnumerable<Entry> completed) {
            var rows=current.ToDictionary(e=>new { e.HostId, e.Id });
            foreach(var entry in completed) {
                Entry live;
                var key=new { entry.HostId, entry.Id };
                if(!rows.TryGetValue(key,out live) || live.State==State.Running) rows[key]=entry;
            }
            return new Activity { Connected=connected, Entries=rows.Values.OrderBy(e=>e.State).ToList() };
        }
        internal bool Acknowledge(IEnumerable<Entry> shown) {
            bool changed=false;
            foreach(var row in shown) {
                Record record;
                if(row.HostId!=null || row.State!=State.Done || row.Completion==null || !chats.TryGetValue(row.Id.ToString("D"),out record) || record.PendingTitle==null) continue;
                if(!row.Completion.Matches(record.Pending??record.Seen)) continue;
                record.PendingTitle=null; record.Pending=null; changed=true;
            }
            return changed;
        }
        static DataContractJsonSerializer Serializer() {
            return new DataContractJsonSerializer(typeof(CompletionLedger),new DataContractJsonSerializerSettings { UseSimpleDictionaryFormat=true });
        }
        internal string Serialize() {
            using (var buffer = new MemoryStream()) {
                Serializer().WriteObject(buffer,this);
                return Encoding.UTF8.GetString(buffer.ToArray());
            }
        }
        internal static CompletionLedger Restore(string json) {
            if (!String.IsNullOrEmpty(json)) {
                try {
                    using (var buffer = new MemoryStream(Encoding.UTF8.GetBytes(json))) {
                        var result = Serializer().ReadObject(buffer) as CompletionLedger;
                        Guid valid;
                        if (result != null && result.chats != null && result.sinceMs > 0 && result.chats.All(p => Guid.TryParseExact(p.Key,"D",out valid) && p.Value != null)) return result;
                    }
                } catch (SerializationException) { }
                catch (System.Xml.XmlException) { }
                catch (FormatException) { }
            }
            return new CompletionLedger();
        }
    }
}
