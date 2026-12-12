using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;

namespace AgentMonitor.App;

/// Small shared building blocks: text, cards, rows, bars, buttons.
static class Ui
{
    public static TextBlock Text(string s, Brush? fg = null, double size = 13, FontWeight? weight = null, bool wrap = true) => new()
    {
        Text = s, Foreground = fg ?? Theme.Text, FontSize = size, FontWeight = weight ?? FontWeights.Normal,
        TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap, TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
        ToolTip = wrap ? null : s,
    };

    public static UIElement Dot(Brush b, double size = 8) => new Ellipse
    {
        Width = size, Height = size, Fill = b, VerticalAlignment = VerticalAlignment.Center,
    };

    public static Border Card(params UIElement[] kids)
    {
        var stack = new StackPanel();
        foreach (var k in kids) { if (stack.Children.Count > 0 && k is FrameworkElement f && f.Margin == default) f.Margin = new Thickness(0, 4, 0, 0); stack.Children.Add(k); }
        return new Border { Background = Theme.Glass, CornerRadius = new CornerRadius(10), Padding = new Thickness(10), Child = stack, Margin = new Thickness(0, 0, 0, 6) };
    }

    public static UIElement Heading(string s) => new TextBlock
    {
        Text = s, Foreground = Theme.Text, FontSize = 14, FontWeight = FontWeights.SemiBold, Margin = new Thickness(2, 4, 0, 4),
    };

    /// A muted label on the left, its value on the right.
    public static UIElement Row(string label, string value, Brush? valueBrush = null)
    {
        var g = new Grid { Margin = new Thickness(0, 2, 0, 0) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.Children.Add(Text(label, Theme.Muted, wrap: false));
        var v = Text(value, valueBrush, wrap: false);
        v.HorizontalAlignment = HorizontalAlignment.Right; v.TextAlignment = TextAlignment.Right; v.Margin = new Thickness(12, 0, 0, 0);
        Grid.SetColumn(v, 1);
        g.Children.Add(v);
        return g;
    }

    /// Dot, title and a right-aligned status.
    public static UIElement Header(string title, string status, Brush color)
    {
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var dot = Dot(color); ((FrameworkElement)dot).Margin = new Thickness(0, 0, 8, 0);
        g.Children.Add(dot);
        var t = Text(title, size: 14, weight: FontWeights.SemiBold, wrap: false); Grid.SetColumn(t, 1); g.Children.Add(t);
        var s = Text(status, color, wrap: false); Grid.SetColumn(s, 2); g.Children.Add(s);
        return g;
    }

    public static UIElement WarningRow(string message, bool danger)
    {
        var g = new Grid { Margin = new Thickness(0, 2, 0, 0) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var brush = danger ? Theme.Danger : Theme.Warning;
        var mark = Text("!", brush, 13, FontWeights.Bold, wrap: false); mark.Margin = new Thickness(0, 0, 8, 0);
        g.Children.Add(mark);
        var t = Text(message, brush); Grid.SetColumn(t, 1); g.Children.Add(t);
        return g;
    }

    public static UIElement Warning(ProjectWarning w) => WarningRow(w.Message, w.Severity == WarningSeverity.Danger);

    /// One quota limit: name and percent over a bar that fills the used part, then the reset time.
    public static UIElement UsageBar(UsageLimit l, bool stale = false)
    {
        var fill = l.UsedFraction >= 1 ? Theme.Danger : l.UsedFraction >= 0.8 ? Theme.Warning : Theme.Accent;
        var track = new Border { Background = Theme.Highlight, CornerRadius = new CornerRadius(3), Height = 6, Margin = new Thickness(0, 3, 0, 0), ClipToBounds = true };
        var bar = new Grid();
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(l.UsedFraction, 0.001), GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(1 - l.UsedFraction, 0), GridUnitType.Star) });
        bar.Children.Add(new Border { Background = fill, Opacity = stale ? 0.5 : 1 });
        track.Child = bar;

        var head = Row(l.Group is { Length: > 0 } g && l.Name is "5h limit" or "Weekly limit" ? $"{g} · {l.Name}" : l.Name, l.PercentText);
        var stack = new StackPanel { Margin = new Thickness(0, 4, 0, 0) };
        stack.Children.Add(head);
        stack.Children.Add(track);
        if (l.Reset is { } r) stack.Children.Add(Text("Resets " + Fmt.Reset(r), Theme.Muted, 11, wrap: false));
        return stack;
    }

    /// A flat text button. The fill shows on hover; there is no outline.
    public static Button TextButton(string label, Action click, Brush? fg = null)
    {
        var b = new Button
        {
            Content = new TextBlock { Text = label, Foreground = fg ?? Theme.Accent, FontSize = 12 },
            Background = Brushes.Transparent, BorderThickness = new Thickness(0), Padding = new Thickness(6, 3, 6, 3),
            Cursor = Cursors.Hand, HorizontalAlignment = HorizontalAlignment.Left, Template = FlatTemplate(),
        };
        b.Click += (_, _) => click();
        return b;
    }

    /// A glyph button from the Windows icon font.
    public static Button IconButton(string glyph, string tip, Action click, bool on = false)
    {
        var b = new Button
        {
            Content = new TextBlock { Text = glyph, FontFamily = Theme.Icons, FontSize = 13, Foreground = on ? Theme.Accent : Theme.Muted },
            Background = on ? Theme.Highlight : Brushes.Transparent, BorderThickness = new Thickness(0), Width = 28, Height = 26,
            Cursor = Cursors.Hand, ToolTip = tip, Template = FlatTemplate(),
        };
        AutomationProperties_SetName(b, tip);
        b.Click += (_, _) => click();
        return b;
    }

    static void AutomationProperties_SetName(DependencyObject d, string name) => System.Windows.Automation.AutomationProperties.SetName(d, name);

    static ControlTemplate FlatTemplate()
    {
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(6));
        border.SetBinding(Border.BackgroundProperty, new System.Windows.Data.Binding("Background") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        border.SetValue(Border.PaddingProperty, new System.Windows.TemplateBindingExtension(Control.PaddingProperty));
        var presenter = new FrameworkElementFactory(typeof(ContentPresenter));
        presenter.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        presenter.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(presenter);
        border.Name = "Fill";
        var template = new ControlTemplate(typeof(Button)) { VisualTree = border };
        var hover = new Trigger { Property = UIElement.IsMouseOverProperty, Value = true };
        hover.Setters.Add(new Setter(Border.BackgroundProperty, Theme.Highlight, "Fill"));
        template.Triggers.Add(hover);
        return template;
    }

    public static void Open(string url)
    {
        // Only the fixed addresses in Links are ever opened, in the default browser.
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { ErrorLog.Shared.Log("open", "could not open a link"); }
    }

    public static IEnumerable<UIElement> Items(params UIElement?[] items) => items.OfType<UIElement>();
}

static class Links
{
    public const string Privacy = "https://kingsandcoffee-dev.github.io/agent-monitor/privacy.html";
    public const string ClaudeUsage = "https://claude.ai/settings/usage";
    public const string GrokUsage = "https://grok.com/dashboard";
}
