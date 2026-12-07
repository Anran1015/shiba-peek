using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Threading;

namespace ShibaPeek {
    internal static class CardClickTarget {
        const int LeftDown = 0x0201, RightDown = 0x0204, MiddleDown = 0x0207, XDown = 0x020B;
        internal static bool ButtonDown(int message) {
            return message==LeftDown || message==RightDown || message==MiddleDown || message==XDown;
        }
        internal static bool CloseForTarget(int message,IntPtr targetRoot,IntPtr cardRoot,IntPtr petRoot) {
            return ButtonDown(message) && targetRoot!=cardRoot && (message!=LeftDown || targetRoot!=petRoot);
        }
    }

    // A visible task card observes button-downs without capturing the mouse or
    // installing any overlay. WindowFromPhysicalPoint compares HWNDs even when
    // the card and the clicked app are on displays with different DPI settings.
    internal sealed class TaskCardOutsideClick : IDisposable {
        const int MouseHook = 14;
        const uint Root = 2;
        [StructLayout(LayoutKind.Sequential)] struct ScreenPoint { public int X, Y; }
        delegate IntPtr HookProc(int code, IntPtr message, IntPtr data);
        [DllImport("user32.dll", EntryPoint="SetWindowsHookExW",SetLastError=true)]
        static extern IntPtr SetWindowsHookEx(int type, HookProc proc, IntPtr module, uint threadId);
        [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hook);
        [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook,int code,IntPtr message,IntPtr data);
        [DllImport("user32.dll")] static extern IntPtr WindowFromPhysicalPoint(ScreenPoint point);
        [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr window,uint type);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] static extern IntPtr GetModuleHandle(string module);

        readonly Window owner, card;
        readonly IntPtr ownerHandle, cardHandle;
        readonly HookProc hookProc;
        readonly MouseButtonEventHandler ownerDown;
        readonly Action dismiss;
        readonly Func<MouseButtonEventArgs,bool> togglesOnRelease;
        IntPtr hook;
        bool disposed, queued;

        public TaskCardOutsideClick(Window pet,Window opened,Func<MouseButtonEventArgs,bool> togglesOnRelease,Action dismiss) {
            this.owner=pet;this.card=opened;this.togglesOnRelease=togglesOnRelease;this.dismiss=dismiss;
            ownerHandle=new WindowInteropHelper(owner).Handle;
            cardHandle=new WindowInteropHelper(card).Handle;
            ownerDown=OwnerPressed;
            owner.AddHandler(Mouse.PreviewMouseDownEvent,ownerDown,true);
            hookProc=Observe;
            hook=SetWindowsHookEx(MouseHook,hookProc,GetModuleHandle(null),0);
            if(hook==IntPtr.Zero)card.Deactivated+=ActivationFallback;
        }

        void OwnerPressed(object sender, MouseButtonEventArgs e) {
            if(disposed)return;
            // Let the normal dog/badge button-up toggle close this same card
            // exactly once. Blank owner pixels and other buttons dismiss on press.
            if(e.ChangedButton==MouseButton.Left && togglesOnRelease(e))return;
            dismiss(); // Never mark the press handled. Drag, context menu and capture still work.
        }
        IntPtr Observe(int code,IntPtr message,IntPtr data) {
            if(code>=0 && !disposed && !queued && CardClickTarget.ButtonDown(message.ToInt32())) {
                var point=(ScreenPoint)Marshal.PtrToStructure(data,typeof(ScreenPoint));
                var target=WindowFromPhysicalPoint(point);
                IntPtr root=target==IntPtr.Zero ? target : GetAncestor(target,Root);
                if(CardClickTarget.CloseForTarget(message.ToInt32(),root,cardHandle,ownerHandle)) QueueClose();
            }
            // The physical click reaches the original recipient exactly once.
            return CallNextHookEx(IntPtr.Zero,code,message,data);
        }
        void QueueClose() {
            if(queued || disposed || card.Dispatcher.HasShutdownStarted)return;
            queued=true;
            card.Dispatcher.BeginInvoke(DispatcherPriority.Input,new Action(()=>{if(!disposed)dismiss();}));
        }
        void ActivationFallback(object sender,EventArgs e) {
            // If global hooks are unavailable, activating another application can
            // still dismiss the card. A pet click follows the WPF path above.
            card.Dispatcher.BeginInvoke(DispatcherPriority.Background,new Action(()=>{
                if(!disposed && !card.IsActive && !owner.IsActive)dismiss();
            }));
        }
        public void Dispose() {
            if(disposed)return;
            disposed=true;
            if(hook!=IntPtr.Zero) { UnhookWindowsHookEx(hook);hook=IntPtr.Zero; }
            card.Deactivated-=ActivationFallback;
            owner.RemoveHandler(Mouse.PreviewMouseDownEvent,ownerDown);
        }
    }
}
