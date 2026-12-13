using System;
using System.Threading.Tasks;
using Windows.Media.Control;
using Windows.UI.ViewManagement;

namespace Isle.Windows;

/// Windows miniplayer bridge.
/// - Any app or browser tab that plays media registers with the system media session;
///   Isle reads and controls it here (Netflix app, Spotify, Chrome, Edge and so on).
/// - Isle's own player window uses CompactOverlay, Windows' always-on-top picture-in-picture mode.
public sealed class VideoBridge
{
    private GlobalSystemMediaTransportControlsSessionManager? _manager;
    public event Action<string, double, double, bool>? StateChanged; // title, position, duration, playing

    public async Task StartAsync()
    {
        _manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
        _manager.CurrentSessionChanged += (_, _) => Hook(_manager.GetCurrentSession());
        Hook(_manager.GetCurrentSession());
    }

    private void Hook(GlobalSystemMediaTransportControlsSession? session)
    {
        if (session is null) return;
        session.TimelinePropertiesChanged += (s, _) => _ = Report(s);
        session.PlaybackInfoChanged += (s, _) => _ = Report(s);
        session.MediaPropertiesChanged += (s, _) => _ = Report(s);
        _ = Report(session);
    }

    private async Task Report(GlobalSystemMediaTransportControlsSession session)
    {
        var media = await session.TryGetMediaPropertiesAsync();
        var timeline = session.GetTimelineProperties();
        var playing = session.GetPlaybackInfo().PlaybackStatus ==
            GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
        StateChanged?.Invoke(media.Title, timeline.Position.TotalSeconds, timeline.EndTime.TotalSeconds, playing);
    }

    private GlobalSystemMediaTransportControlsSession? Current => _manager?.GetCurrentSession();
    public Task Toggle() => Current?.TryTogglePlayPauseAsync().AsTask() ?? Task.CompletedTask;
    public Task Seek(double fraction)
    {
        var session = Current;
        if (session is null) return Task.CompletedTask;
        var end = session.GetTimelineProperties().EndTime;
        return session.TryChangePlaybackPositionAsync((long)(end.Ticks * fraction)).AsTask();
    }

    /// For Isle's own player window: enter or leave always-on-top compact overlay.
    public static async Task<bool> SetCompactOverlay(bool on) =>
        await ApplicationView.GetForCurrentView().TryEnterViewModeAsync(
            on ? ApplicationViewMode.CompactOverlay : ApplicationViewMode.Default);
}
