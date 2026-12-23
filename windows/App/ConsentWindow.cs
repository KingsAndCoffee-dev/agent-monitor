using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace AgentMonitor.App;

/// First run: which AI tools may be read. Nothing is ticked for the user.
sealed class ConsentWindow : Window
{
    public ConsentWindow(AppSettings settings)
    {
        Title = "Agent Monitor";
        Width = 440; SizeToContent = SizeToContent.Height; ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = new SolidColorBrush(Color.FromRgb(0x14, 0x17, 0x1B));
        Foreground = Theme.Text; FontFamily = Theme.Font; FontSize = 13;

        var body = new StackPanel { Margin = new Thickness(14) };
        body.Children.Add(Ui.Text("Which AI tools may Agent Monitor read?", size: 15, weight: FontWeights.SemiBold));
        body.Children.Add(Ui.Text("It reads only what you tick, on this computer. Nothing is uploaded.", Theme.Muted));
        var boxes = Consent.Sources.Select(s =>
        {
            var box = new CheckBox { Content = s.Name + (Consent.Found(s) ? " (found)" : " (not found)"), Foreground = Theme.Text, Margin = new Thickness(0, 10, 0, 2) };
            body.Children.Add(box);
            body.Children.Add(Ui.Text(s.Reads, Theme.Muted, 12));
            return box;
        }).ToArray();
        body.Children.Add(Ui.TextButton("Privacy and terms", () => Ui.Open(Links.Privacy)));
        body.Children.Add(Ui.TextButton("Allow ticked", () =>
        {
            settings.Allow(boxes[0].IsChecked == true, boxes[1].IsChecked == true, boxes[2].IsChecked == true, boxes.Length > 3 && boxes[3].IsChecked == true);
            Close();
        }));
        body.Children.Add(Ui.TextButton("Not now", Close));
        Content = body;
    }
}
