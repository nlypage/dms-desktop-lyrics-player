# Desktop Lyrics Player

DMS desktop widget that shows lyrics the way the D-Island player does. Not a
reimplementation: it draws with the shell's own `LyricsOverlay`, so word
highlighting, line motion and the search spinner are identical. When lyrics
are not found, or the track is instrumental, the widget stays empty.

![Desktop Lyrics Player](screenshot.png)

Under the lyrics: the title and artist line, a wave seek bar, transport
buttons. Same `MediaTransportButton` and `MediaSeekbar` as the island, same
colors taken from the album art.

## Install

Requires DMS 2.1 or newer.

```bash
git clone https://github.com/nlypage/dms-desktop-lyrics-player \
  ~/.config/dms/plugins/desktopLyricsPlayer
```

Enable it in Settings > Plugins, then right-click the desktop and add
"Desktop Lyrics Player" in the widget editor.

## Usage

- Click the title line to play/pause. Buttons do what they show.
- Scroll wheel over the background changes volume. Over the lyrics it enters
  browse mode; the heart button returns to following the track.
- Keys while focused: Space, arrows (seek and volume), M mute, N/P skip
  tracks.

## Settings

- Content opacity (20-100%)
- Show or hide the shuffle and repeat buttons
- Hide the widget when nothing is playing

## Notes

The plugin holds its own `LyricsSubscription` and passes the controller to
the overlay through its `lyrics` property. This is deliberate: the overlay
subscribes only while visible, and hiding it churns `LyricsService` enough
to wedge `controller.track` in a binding loop, after which lyrics stop
loading everywhere.

## License

MIT
