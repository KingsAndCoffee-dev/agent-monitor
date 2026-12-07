using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shell;
using System.Windows.Threading;

namespace AgentMonitor.App;

/// The floating panel: one column, never wider than `Theme.PanelMaxWidth`. Simple view has a fixed
/// width and only its height changes.
sealed class MainWindow : Window
{
    readonly AppSettings settings;
    readonly Views views;
    readonly Grid root = new() { Background = Theme.Bg };
    readonly StackPanel tabs = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(10, 0, 10, 6) };
    readonly StackPanel content = new() { Margin = new Thickness(10, 0, 10, 4) };
    readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Focusable = false };
    readonly StackPanel header = new() { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
    readonly TextBlock footer = Ui.Text("", Theme.Muted, 11, wrap: false);
    readonly Grid footerBar = new();
    readonly Border headerBar = new() { Padding = new Thickness(12, 6, 6, 6), Background = Brushes.Transparent };
    readonly DispatcherTimer fitTimer = new();

    MonitorTab tab = MonitorTab.Claude;
    Snapshot snapshot = Snapshot.Empty;
    double detailedWidth = 380, detailedHeight = 520;
    bool simpleApplied;
    TimeSpan nextDelay = Theme.FitDelay;
    public Action OpenSettings { get; set; } = () => { };

    public MainWindow(AppSettings settings, Views views)
    {
        this.settings = settings;
        this.views = views;
        Title = "Agent Monitor";
        Background = Brushes.Transparent;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.CanResize;
        ShowInTaskbar = true;
        FontFamily = Theme.Font;
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        WindowChrome.SetWindowChrome(this, new WindowChrome
        {
            CaptionHeight = 0, ResizeBorderThickness = new Thickness(6), GlassFrameThickness = new Thickness(-1), CornerRadius = new CornerRadius(0),
            UseAeroCaptionButtons = false,
        });
        TaskbarItemInfo = new TaskbarItemInfo();

        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        BuildHeader();
        Grid.SetRow(tabs, 1); root.Children.Add(tabs);
        scroll.Content = content;
        Grid.SetRow(scroll, 2); root.Children.Add(scroll);
        footer.Margin = new Thickness(0);
        footer.TextTrimming = TextTrimming.CharacterEllipsis;
        var credit = Ui.Text("Made by Kings & Coffee", Theme.Muted, 11, wrap: false);
        credit.HorizontalAlignment = HorizontalAlignment.Right;
        footerBar.Margin = new Thickness(12, 0, 12, 8);
        footerBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footerBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(credit, 1);
        footerBar.Children.Add(footer); footerBar.Children.Add(credit);
        Grid.SetRow(footerBar, 3); root.Children.Add(footerBar);
        Content = root;

        fitTimer.Tick += (_, _) => { fitTimer.Stop(); FitSimpleHeight(); };
        content.SizeChanged += (_, _) => ScheduleFit(Theme.FitDelay);
        Closing += (s, e) => { e.Cancel = true; SaveFrame(); Hide(); };    // the tray keeps the app running
        SourceInitialized += (_, _) =>
        {
            var source = (HwndSource)PresentationSource.FromVisual(this)!;
            source.CompositionTarget.BackgroundColor = Colors.Transparent;
            Native.StyleWindow(source.Handle);
            source.AddHook(WndProc);
        };
        settings.Changed += () => Dispatcher.BeginInvoke(ApplySettings);
        RestoreFrame();
        ApplySettings();
    }

    // MARK: Header

    void BuildHeader()
    {
        var bar = new Grid();
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.Children.Add(Ui.Text("Agent Monitor", size: 14, weight: FontWeights.SemiBold, wrap: false));
        Grid.SetColumn(header, 1); bar.Children.Add(header);
        headerBar.Child = bar;
        headerBar.MouseLeftButtonDown += (_, e) => { if (e.ButtonState == System.Windows.Input.MouseButtonState.Pressed) DragMove(); };
        Grid.SetRow(headerBar, 0); root.Children.Add(headerBar);
    }

    void RebuildHeaderButtons()
    {
        header.Children.Clear();
        header.Children.Add(Ui.IconButton("", settings.Pinned ? "Always on top: on" : "Always on top: off", () => settings.Pinned = !settings.Pinned, settings.Pinned));
        header.Children.Add(Ui.IconButton(settings.SimpleView ? "" : "", settings.SimpleView ? "Detailed view" : "Simple view", () => settings.SimpleView = !settings.SimpleView, settings.SimpleView));
        header.Children.Add(Ui.IconButton("", "Settings", () => OpenSettings()));
        header.Children.Add(Ui.IconButton("", "Hide to the notification area", Hide));
    }

    // MARK: Render

    public void Show(Snapshot s)
    {
        snapshot = s;
        Render();
    }

    void Render()
    {
        var now = DateTimeOffset.Now;
        var visible = views.Visible().ToList();
        if (!visible.Contains(tab)) tab = visible[0];

        tabs.Children.Clear();
        tabs.Visibility = settings.SimpleView ? Visibility.Collapsed : Visibility.Visible;
        foreach (var t in visible) tabs.Children.Add(TabButton(t, now));

        content.Children.Clear();
        foreach (var el in settings.SimpleView ? views.Simple(snapshot, now) : views.Body(tab, snapshot, now)) content.Children.Add(el);

        footerBar.Visibility = settings.SimpleView ? Visibility.Collapsed : Visibility.Visible;
        footer.Text = $"Daemon: {snapshot.Commands.DaemonState}    Updated {Fmt.Time(snapshot.At)}";
    }

    UIElement TabButton(MonitorTab t, DateTimeOffset now)
    {
        var selected = t == tab;
        var label = new StackPanel { Orientation = Orientation.Horizontal };
        var dot = Ui.Dot(views.Dot(t, snapshot, now), 7); ((FrameworkElement)dot).Margin = new Thickness(0, 0, 6, 0);
        label.Children.Add(dot);
        label.Children.Add(new TextBlock { Text = Views.Title(t), Foreground = selected ? Theme.Text : Theme.Muted, FontSize = 12.5 });
        var b = new Button
        {
            Content = label, Padding = new Thickness(9, 5, 9, 5), Margin = new Thickness(0, 0, 4, 0), BorderThickness = new Thickness(0),
            Background = selected ? Theme.Highlight : Brushes.Transparent, Cursor = System.Windows.Input.Cursors.Hand, Focusable = true,
            Template = TabTemplate(),
        };
        b.Click += (_, _) => { tab = t; Render(); };
        return b;
    }

    /// Selection is fill only: no outline and no focus box.
    static ControlTemplate TabTemplate()
    {
        var border = new FrameworkElementFactory(typeof(Border)) { Name = "Fill" };
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(6));
        border.SetBinding(Border.BackgroundProperty, new System.Windows.Data.Binding("Background") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        border.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));
        border.AppendChild(new FrameworkElementFactory(typeof(ContentPresenter)));
        return new ControlTemplate(typeof(Button)) { VisualTree = border };
    }

    // MARK: Settings and size

    void ApplySettings()
    {
        Topmost = settings.Pinned;
        RebuildHeaderButtons();
        var simple = settings.SimpleView;
        if (simple == simpleApplied && IsInitialized && MinWidth > 0) { Render(); return; }
        if (simple)
        {
            if (simpleApplied == false && IsLoaded) { detailedWidth = Width; detailedHeight = Height; }
            MinWidth = MaxWidth = Theme.SimpleWidth; Width = Theme.SimpleWidth;
            MinHeight = Theme.SimpleMinHeight; MaxHeight = double.PositiveInfinity;
            ResizeMode = ResizeMode.CanResize;
        }
        else
        {
            MinWidth = Theme.PanelMinWidth; MaxWidth = Theme.PanelMaxWidth; MinHeight = Theme.PanelMinHeight; MaxHeight = double.PositiveInfinity;
            Width = Math.Clamp(detailedWidth, Theme.PanelMinWidth, Theme.PanelMaxWidth);
            Height = Math.Max(detailedHeight, Theme.PanelMinHeight);
            BeginAnimation(HeightProperty, null);
        }
        simpleApplied = simple;
        Render();
        if (simple) ScheduleFit(Theme.FitDelay);
        ClampToScreen();
    }

    /// Never taller than the screen, never off it.
    void ClampToScreen()
    {
        var area = SystemParameters.WorkArea;
        if (Height > area.Height) Height = area.Height;
        if (!double.IsNaN(Left) && Left + Width > area.Right) Left = Math.Max(area.Left, area.Right - Width);
        if (!double.IsNaN(Top) && Top + Height > area.Bottom) Top = Math.Max(area.Top, area.Bottom - Height);
        if (!double.IsNaN(Left) && Left < area.Left) Left = area.Left;
        if (!double.IsNaN(Top) && Top < area.Top) Top = area.Top;
    }

    void RestoreFrame()
    {
        if (settings.Width is { } w) detailedWidth = w;
        if (settings.Height is { } h) detailedHeight = h;
        if (settings.Left is { } l && settings.Top is { } t)
        {
            WindowStartupLocation = WindowStartupLocation.Manual; Left = l; Top = t;
        }
        else
        {
            WindowStartupLocation = WindowStartupLocation.Manual;
            var area = SystemParameters.WorkArea;
            Left = area.Right - detailedWidth - 16; Top = area.Top + 16;
        }
        Width = detailedWidth; Height = detailedHeight;
    }

    void SaveFrame()
    {
        if (WindowState != WindowState.Normal) return;
        if (!settings.SimpleView) { detailedWidth = Width; detailedHeight = Height; }
        settings.Left = Left; settings.Top = Top; settings.Width = detailedWidth; settings.Height = detailedHeight;
        settings.Save();
    }

    // MARK: Simple view: the height follows the content, after a pause, eased

    void ScheduleFit(TimeSpan delay)
    {
        if (!settings.SimpleView || !IsLoaded) return;
        fitTimer.Stop();
        fitTimer.Interval = delay;
        fitTimer.Start();
    }

    void FitSimpleHeight()
    {
        if (!settings.SimpleView) return;
        root.Measure(new Size(Theme.SimpleWidth, double.PositiveInfinity));
        var want = Math.Clamp(root.DesiredSize.Height + 4, Theme.SimpleMinHeight, SystemParameters.WorkArea.Height);
        var from = ActualHeight;
        if (Math.Abs(want - from) < 1) return;
        if (Theme.ReduceMotion) { BeginAnimation(HeightProperty, null); Height = want; return; }
        var animation = new DoubleAnimation(from, want, Theme.FitDuration) { EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseInOut } };
        animation.Completed += (_, _) => { BeginAnimation(HeightProperty, null); Height = want; };
        BeginAnimation(HeightProperty, animation);
    }

    IntPtr WndProc(IntPtr hwnd, int msg, IntPtr w, IntPtr l, ref bool handled)
    {
        if (msg == Native.WmEnterSizeMove)
        {
            // Grabbing an edge stops any fit in progress so the user's drag is not fought.
            fitTimer.Stop();
            var h = ActualHeight; BeginAnimation(HeightProperty, null); Height = h;
        }
        else if (msg == Native.WmExitSizeMove)
        {
            SaveFrame();
            ScheduleFit(Theme.FitDelayAfterDrag);
        }
        return IntPtr.Zero;
    }

    // MARK: Icons

    /// The taskbar shows a busy bar while a job runs and a full one while "done" shows.
    public void ShowProgress(IconState state)
    {
        TaskbarItemInfo.ProgressState = state switch
        {
            IconState.Running => TaskbarItemProgressState.Indeterminate,
            IconState.Done => TaskbarItemProgressState.Normal,
            _ => TaskbarItemProgressState.None,
        };
        if (state == IconState.Done) TaskbarItemInfo.ProgressValue = 1;
    }

    public void Flash() => Native.Flash(new WindowInteropHelper(this).EnsureHandle());

    public void Toggle()
    {
        if (IsVisible && WindowState != WindowState.Minimized) { SaveFrame(); Hide(); }
        else { Show(); WindowState = WindowState.Normal; Activate(); }
    }
}
