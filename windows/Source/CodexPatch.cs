using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;

namespace ShibaPeek {
    // Codex uses arrays of keys/indices (Immer patches), not JSON Pointer strings.
    // Copy only the edited path so a failing batch leaves the last snapshot untouched.
    internal static class CodexPatch {
        internal static bool Apply(object root, IDictionary<string,object> patch, out object result) {
            result=root;
            object op, rawPath, value;
            if (patch==null || !patch.TryGetValue("op",out op) || !patch.TryGetValue("path",out rawPath)) return false;
            string operation=op as string;
            var path=rawPath as IList;
            bool hasValue=patch.TryGetValue("value",out value);
            if (path==null || path.Count>128 || (operation!="remove" && (!hasValue || (operation!="add" && operation!="replace")))) return false;
            if (path.Count==0) { result=operation=="remove" ? null : value; return true; }
            return Edit(root,path,0,operation,value,out result);
        }

        static bool Edit(object root, IList path, int depth, string op, object value, out object result) {
            result=root;
            bool last=depth+1==path.Count;
            string key=path[depth] as string;
            if (key!=null && key!="-") {
                var original=root as IDictionary<string,object>;
                if (original==null) return false;
                var copy=new Dictionary<string,object>(original,StringComparer.Ordinal);
                if (last && op=="remove") copy.Remove(key);
                else if (last) copy[key]=value;
                else {
                    object child;
                    if (!original.TryGetValue(key,out child)) {
                        if (op!="add") return false;
                        string next=path[depth+1] as string;
                        child=next!=null && next!="-" ? (object)new Dictionary<string,object>() : new object[0];
                    }
                    if (!Edit(child,path,depth+1,op,value,out child)) return false;
                    copy[key]=child;
                }
                result=copy;
                return true;
            }
            var array=root as IList;
            if (array==null) return false;
            int index;
            if (key=="-" && last && op=="add") index=array.Count;
            else {
                long raw;
                if (!Integer(path[depth],out raw) || raw<0 || raw>array.Count) return false;
                index=(int)raw;
            }
            var items=array.Cast<object>().ToList();
            if (last && op=="add") items.Insert(index,value);
            else if (index==items.Count) return false;
            else if (!last) {
                object child;
                if (!Edit(items[index],path,depth+1,op,value,out child)) return false;
                items[index]=child;
            } else if (op=="replace") items[index]=value;
            else items.RemoveAt(index);
            result=items.ToArray();
            return true;
        }

        internal static bool Integer(object value, out long number) {
            if (value is int) { number=(int)value; return true; }
            if (value is long) { number=(long)value; return true; }
            if (value is decimal) {
                var d=(decimal)value;
                if (d>=long.MinValue && d<=long.MaxValue && d==decimal.Truncate(d)) { number=(long)d; return true; }
            }
            if (value is double) {
                var d=(double)value;
                if (d>=long.MinValue && d<9223372036854775808.0 && d==Math.Truncate(d)) { number=(long)d; return true; }
            }
            number=0;
            return false;
        }
    }
}
