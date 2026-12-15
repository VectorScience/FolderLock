using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace FolderLock {
    public sealed class PlayerPalette {
        public readonly Color Background, Surface, Text, Secondary, Border, Accent, AccentText, Selected, SelectedText, Hover, Focus;

        public PlayerPalette(bool dark, bool highContrast) {
            if (highContrast) {
                Background = SystemColors.Control; Surface = SystemColors.Window; Text = SystemColors.WindowText;
                Secondary = SystemColors.WindowText; Border = SystemColors.WindowText;
                Accent = Selected = Hover = SystemColors.Highlight;
                AccentText = SelectedText = SystemColors.HighlightText; Focus = SystemColors.Highlight;
            } else if (dark) {
                Background = Hex("#121A26"); Surface = Hex("#1C2737"); Text = Hex("#F3F7FF");
                Secondary = Hex("#B8C8DC"); Border = Hex("#8296B0");
                Accent = Hex("#255187"); AccentText = Color.White; Selected = Hex("#324D70"); SelectedText = Color.White;
                Hover = Hex("#2B3E57"); Focus = Hex("#90C9FF");
            } else {
                Background = Hex("#EDF2F8"); Surface = Color.White; Text = Hex("#172437");
                Secondary = Hex("#475A72"); Border = Hex("#657A96");
                Accent = Hex("#214F81"); AccentText = Color.White; Selected = Hex("#D7E8FC"); SelectedText = Hex("#162A45");
                Hover = Hex("#DFEAF8"); Focus = Hex("#235C97");
            }
        }

        static Color Hex(string value) { return ColorTranslator.FromHtml(value); }

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

        public static void ApplyTitleBar(IntPtr window, bool dark) {
            int value = dark ? 1 : 0;
            if (DwmSetWindowAttribute(window, 20, ref value, sizeof(int)) != 0)
                DwmSetWindowAttribute(window, 19, ref value, sizeof(int));
        }

        public void StyleButton(Button button, bool primary) {
            button.UseVisualStyleBackColor = false;
            button.FlatStyle = FlatStyle.Flat;
            button.BackColor = primary ? Accent : Surface;
            button.ForeColor = primary ? AccentText : Text;
            button.FlatAppearance.BorderColor = Border;
            button.FlatAppearance.MouseOverBackColor = primary ? Accent : Hover;
            button.FlatAppearance.MouseDownBackColor = primary ? Accent : Hover;
        }
    }

    public sealed class PlayerLibraryView : ListView {
        const int PreviewHeight = 82;
        const int SetIconSpacing = 0x1000 + 53;
        int previewColumnWidth;
        readonly ImageList spacing = new ImageList { ImageSize = new Size(146, 82), ColorDepth = ColorDepth.Depth32Bit };
        readonly Bitmap placeholder = new Bitmap(146, 82);
        readonly Dictionary<string,Bitmap> images = new Dictionary<string,Bitmap>(StringComparer.Ordinal);
        readonly Queue<string> imageOrder = new Queue<string>();
        readonly Dictionary<string,ListViewItem> pending = new Dictionary<string,ListViewItem>(StringComparer.Ordinal);
        PlayerPalette palette = new PlayerPalette(false, false);
        public bool PreviewAvailable { get; set; }

        public PlayerLibraryView() {
            DoubleBuffered = true;
            OwnerDraw = true;
            spacing.Images.Add(placeholder);
            LargeImageList = spacing;
        }

        public void ApplyPalette(PlayerPalette value) {
            palette = value;
            BackColor = value.Surface;
            ForeColor = value.Text;
            Invalidate(true);
        }

        [DllImport("user32.dll")]
        static extern IntPtr SendMessage(IntPtr window, int message, IntPtr wParam, IntPtr lParam);

        public void ArrangePreviews() {
            // Keep room for the scrollbar even before the first paint decides whether to show it.
            previewColumnWidth = Math.Max(32, (ClientSize.Width - SystemInformation.VerticalScrollBarWidth - 12) / 2);
            int rowHeight = PreviewHeight + Font.Height + 20;
            SendMessage(Handle, SetIconSpacing, IntPtr.Zero, (IntPtr)((rowHeight << 16) | previewColumnWidth));
            ArrangeIcons(ListViewAlignment.Top);
        }

        protected override void OnSizeChanged(EventArgs e) {
            base.OnSizeChanged(e);
            if (IsHandleCreated && View == View.LargeIcon) ArrangePreviews();
        }

        protected override void OnHandleCreated(EventArgs e) {
            base.OnHandleCreated(e);
            if (View == View.LargeIcon) ArrangePreviews();
        }

        protected override void OnDrawColumnHeader(DrawListViewColumnHeaderEventArgs e) {
            PaintText(e.Graphics, e.Bounds, e.Header.Text, palette.Background, palette.Text);
            using (var pen = new Pen(palette.Border))
                e.Graphics.DrawLine(pen, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);
        }

        protected override void OnDrawSubItem(DrawListViewSubItemEventArgs e) {
            bool selected = e.Item.Selected;
            var background = selected ? palette.Selected : palette.Surface;
            var foreground = selected ? palette.SelectedText : (e.ColumnIndex == 0 ? palette.Text : palette.Secondary);
            PaintText(e.Graphics, e.Bounds, e.SubItem.Text, background, foreground);
            if (selected && Focused) {
                using (var pen = new Pen(palette.Focus)) {
                    e.Graphics.DrawLine(pen, e.Bounds.Left, e.Bounds.Top, e.Bounds.Right, e.Bounds.Top);
                    e.Graphics.DrawLine(pen, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);
                }
            }
        }

        protected override void OnDrawItem(DrawListViewItemEventArgs e) {
            if (View != View.LargeIcon) return;
            var item = e.Item;
            var file = item.Tag as FileInfo;
            Rectangle icon = item.GetBounds(ItemBoundsPortion.Icon);
            if (icon.Width <= 0 || icon.Height <= 0 || previewColumnWidth == 0) return;
            var picture = new Rectangle(e.Bounds.Left + 4, icon.Top + 2, previewColumnWidth - 8, PreviewHeight);
            var caption = new Rectangle(picture.Left, picture.Bottom + 2, picture.Width, Font.Height + 5);
            var background = item.Selected ? palette.Selected : palette.Surface;
            var foreground = item.Selected ? palette.SelectedText : palette.Text;
            using (var brush = new SolidBrush(background)) e.Graphics.FillRectangle(brush, Rectangle.Union(picture, caption));
            using (var brush = new SolidBrush(palette.Background)) e.Graphics.FillRectangle(brush, picture);
            Bitmap thumbnail;
            if (file != null && images.TryGetValue(file.FullName, out thumbnail) && thumbnail != null) {
                double scale = Math.Min((double)picture.Width / thumbnail.Width, (double)picture.Height / thumbnail.Height);
                int width = Math.Max(1, (int)(thumbnail.Width * scale)), height = Math.Max(1, (int)(thumbnail.Height * scale));
                e.Graphics.DrawImage(thumbnail, new Rectangle(picture.X + (picture.Width - width) / 2, picture.Y + (picture.Height - height) / 2, width, height));
            } else {
                string label = file == null ? "文件夹" : "无预览";
                if (file != null && PreviewAvailable && !images.ContainsKey(file.FullName)) {
                    pending[file.FullName] = item;
                    label = "载入预览…";
                }
                TextRenderer.DrawText(e.Graphics, label, Font, picture, palette.Secondary,
                    TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            }
            using (var pen = new Pen(item.Selected ? palette.Focus : palette.Border))
                e.Graphics.DrawRectangle(pen, picture.X, picture.Y, picture.Width - 1, picture.Height - 1);
            PaintText(e.Graphics, caption, item.Text, background, foreground);
            if (item.Selected && Focused) ControlPaint.DrawFocusRectangle(e.Graphics, caption, palette.Focus, background);
        }

        void PaintText(Graphics graphics, Rectangle bounds, string text, Color background, Color foreground) {
            using (var brush = new SolidBrush(background)) graphics.FillRectangle(brush, bounds);
            bounds.Inflate(-5, 0);
            TextRenderer.DrawText(graphics, text, Font, bounds, foreground,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }

        public string NextPreview() {
            if (View != View.LargeIcon || !Visible || !PreviewAvailable) return null;
            foreach (var request in pending.ToArray()) {
                pending.Remove(request.Key);
                if (request.Value.ListView == this && request.Value.Bounds.IntersectsWith(ClientRectangle) && !images.ContainsKey(request.Key))
                    return request.Key;
            }
            return null;
        }

        public void ShowPreview(string path, Bitmap bitmap) {
            if (images.ContainsKey(path)) { if (bitmap != null) bitmap.Dispose(); return; }
            while (images.Count >= 64) {
                string old = imageOrder.Dequeue();
                if (images[old] != null) images[old].Dispose();
                images.Remove(old);
            }
            imageOrder.Enqueue(path);
            images.Add(path, bitmap);
            Invalidate();
        }

        public void ClearPreviews() {
            foreach (var image in images.Values) if (image != null) image.Dispose();
            images.Clear();
            pending.Clear();
            imageOrder.Clear();
        }

        protected override void Dispose(bool disposing) {
            if (disposing) {
                ClearPreviews();
                LargeImageList = null;
                spacing.Dispose();
                placeholder.Dispose();
            }
            base.Dispose(disposing);
        }
    }

    public sealed class PlayerPreviewReader {
        readonly Type storage, clip, composition, precision;
        readonly MethodInfo asTask, asStream, addClip;

        public PlayerPreviewReader(Type storage, Type clip, Type composition, Type precision, Type taskExtensions, Type streamExtensions) {
            this.storage = storage; this.clip = clip; this.composition = composition; this.precision = precision;
            asTask = taskExtensions.GetMethods().Single(method => method.Name == "AsTask" && method.IsGenericMethodDefinition &&
                method.GetGenericArguments().Length == 1 && method.GetParameters().Length == 2 &&
                method.GetParameters()[0].ParameterType.Name == "IAsyncOperation`1" && method.GetParameters()[1].ParameterType == typeof(CancellationToken));
            asStream = streamExtensions.GetMethods().Single(method => method.Name == "AsStreamForRead" && method.GetParameters().Length == 1);
            addClip = typeof(ICollection<>).MakeGenericType(clip).GetMethod("Add");
        }

        async Task<object> ReadAsync(MethodInfo method, object instance, object[] args, CancellationToken cancellation) {
            cancellation.ThrowIfCancellationRequested();
            var task = (Task)asTask.MakeGenericMethod(method.ReturnType.GetGenericArguments()).Invoke(null,
                new[] { method.Invoke(instance, args), (object)cancellation });
            await task.ConfigureAwait(false);
            return task.GetType().GetProperty("Result").GetValue(task, null);
        }

        public Task<Bitmap> Read(string path, CancellationToken cancellation) {
            return Task.Run(async () => {
                object file = null, video = null, timeline = null, clips = null, image = null;
                try {
                    file = await ReadAsync(storage.GetMethod("GetFileFromPathAsync"), null, new object[] { path }, cancellation).ConfigureAwait(false);
                    video = await ReadAsync(clip.GetMethod("CreateFromFileAsync"), null, new[] { file }, cancellation).ConfigureAwait(false);
                    timeline = Activator.CreateInstance(composition);
                    clips = composition.GetProperty("Clips").GetValue(timeline, null);
                    addClip.Invoke(clips, new[] { video });
                    var duration = (TimeSpan)clip.GetProperty("OriginalDuration").GetValue(video, null);
                    var time = TimeSpan.FromTicks(Math.Min(TimeSpan.TicksPerSecond, duration.Ticks / 4));
                    image = await ReadAsync(composition.GetMethod("GetThumbnailAsync"), timeline,
                        new[] { (object)time, 160, 0, Enum.Parse(precision, "NearestFrame") }, cancellation).ConfigureAwait(false);
                    using (var stream = (Stream)asStream.Invoke(null, new[] { image }))
                    using (var frame = Image.FromStream(stream)) {
                        double scale = Math.Min(160.0 / frame.Width, 100.0 / frame.Height);
                        return new Bitmap(frame, Math.Max(1, (int)(frame.Width * scale)), Math.Max(1, (int)(frame.Height * scale)));
                    }
                } finally {
                    foreach (object value in new[] { image, clips, timeline, video, file }) {
                        if (value != null && Marshal.IsComObject(value)) Marshal.ReleaseComObject(value);
                    }
                }
            }, cancellation);
        }

        public static void Discard(Task<Bitmap> task) {
            if (task == null) return;
            task.ContinueWith(finished => {
                if (finished.Status == TaskStatus.RanToCompletion && finished.Result != null) finished.Result.Dispose();
                else if (finished.IsFaulted) GC.KeepAlive(finished.Exception);
            }, TaskScheduler.Default);
        }
    }
}
