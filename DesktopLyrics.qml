import QtQuick
import Quickshell.Services.Mpris
import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins
import qs.Modules.DDash
import qs.Modules.DDash.Media

// The island player, turned inside out: the lyrics are rendered by the very
// same LyricsOverlay the dash/island media tab uses — word sweep, line-follow
// spring, loading and instrumental states and all — just without its card
// background. The transport shrinks to compact pills of the same
// MediaTransportButton the island uses.
DesktopPluginComponent {
    id: root

    // Read by DesktopWidgetContent when the wrapper stores the first-run size.
    property real defaultWidth: 560
    property real defaultHeight: 360

    minWidth: 260
    minHeight: 200

    readonly property bool acceptsKeyboardFocus: true

    property real playerOpacity: (root.pref("opacity", 100, root.settingsRev)) / 100
    property bool autoHide: root.pref("autoHide", false, root.settingsRev)
    property bool showExtras: root.pref("showExtras", true, root.settingsRev)
    property real _previousVolume: 0

    // Desktop widgets keep per-instance config; the settings page may also
    // write global plugin settings. Instance values win, then global, then
    // the defaults here. settingsRev re-evaluates on pluginDataChanged.
    property int settingsRev: 0
    readonly property var globalData: SettingsData.getPluginSettingsForPlugin(pluginId) ?? ({})

    function pref(key, defaultValue, _rev) {
        const local = root.pluginData;
        if (local && key in local)
            return local[key];
        const global = root.globalData;
        if (global && key in global)
            return global[key];
        return defaultValue;
    }

    Connections {
        target: pluginService
        enabled: pluginService !== null

        function onPluginDataChanged(changedPluginId) {
            if (changedPluginId === pluginId)
                root.settingsRev++;
        }
    }

    // ------------------------------------------------------------------ data

    // Minimal stand-in for MediaPlayerTab's root: exactly the properties the
    // shell's media components read off their `player`.
    QtObject {
        id: mediaCtx

        property MprisPlayer activePlayer: MprisController.activePlayer
        readonly property real stableLength: MprisController.activePlayerStableLength
        readonly property bool __isChromeBrowser: {
            if (!activePlayer?.identity)
                return false;
            const id = activePlayer.identity.toLowerCase();
            return id.includes("chrome") || id.includes("chromium");
        }
        readonly property bool usePlayerVolume: activePlayer && activePlayer.volumeSupported && !__isChromeBrowser
        readonly property var presentation: presentationSource.current
        readonly property bool live: root.visible
        property bool isSeeking: false
        readonly property color accent: MediaAccentService.accent

        function cycleLoopState() {
            if (!activePlayer?.canControl || !activePlayer.loopSupported)
                return;
            switch (activePlayer.loopState) {
            case MprisLoopState.None:
                activePlayer.loopState = MprisLoopState.Playlist;
                break;
            case MprisLoopState.Playlist:
                activePlayer.loopState = MprisLoopState.Track;
                break;
            case MprisLoopState.Track:
                activePlayer.loopState = MprisLoopState.None;
                break;
            }
        }
    }

    MediaPresentation {
        id: presentationSource
        player: mediaCtx
    }

    readonly property var presentation: mediaCtx.presentation

    // Volume mirrors MediaPlayerTab so the wheel and mute do exactly what the
    // island's volume panel does.
    readonly property bool volumeAvailable: !!((mediaCtx.activePlayer && mediaCtx.activePlayer.volumeSupported && !mediaCtx.__isChromeBrowser) || (AudioService.sink && AudioService.sink.audio))
    readonly property real currentVolume: mediaCtx.usePlayerVolume ? (mediaCtx.activePlayer?.volume ?? 0) : (AudioService.sink?.audio?.volume ?? 0)
    readonly property real maxVolumePercent: mediaCtx.usePlayerVolume ? 100 : AudioService.sinkMaxVolume

    function setVolume(ratio) {
        if (!volumeAvailable)
            return;
        const clamped = Math.min(maxVolumePercent / 100, Math.max(0, ratio));
        SessionData.suppressOSDTemporarily();
        if (mediaCtx.usePlayerVolume) {
            if (mediaCtx.activePlayer)
                mediaCtx.activePlayer.volume = clamped;
            return;
        }
        const audio = AudioService.sink?.audio;
        if (!audio)
            return;
        audio.volume = clamped;
        if (clamped > 0)
            audio.muted = false;
    }

    function adjustVolume(step) {
        setVolume((Math.round(currentVolume * 100) + step) / 100);
    }

    function toggleMute() {
        if (!volumeAvailable)
            return;
        if (!mediaCtx.usePlayerVolume && AudioService.sink?.audio) {
            SessionData.suppressOSDTemporarily();
            AudioService.sink.audio.muted = !AudioService.sink.audio.muted;
            return;
        }
        if (currentVolume > 0) {
            root._previousVolume = currentVolume;
            setVolume(0);
            return;
        }
        setVolume(root._previousVolume > 0 ? root._previousVolume : 0.5);
    }

    readonly property bool lyricsWanted: DMSService.capabilities.includes("lyrics") && LyricsService.allowed
    // "none"/"error"/"instrumental" mean there is nothing to show: the stage
    // stays empty instead of rendering the overlay's status message. Read the
    // state off the singleton the overlay itself binds to (LyricsService is a
    // singleton, so the dependency is tracked properly; LyricsService.controller
    // alone can be null and its .state on a var would not notify).
    readonly property string lyricsState: LyricsService.controller?.state ?? ""
    readonly property bool lyricsShowable: !!root.presentation
            && !["none", "error", "instrumental"].includes(root.lyricsState)

    // The subscription must outlive the overlay: LyricsOverlay subscribes only
    // while visible, and tearing that down with the stage gate churns
    // LyricsService's enabled/track bindings, which can wedge the whole lyrics
    // pipeline (binding loop on controller.track, no fetches anywhere). Feed the
    // overlay the controller through `lyrics` instead and hold one stable ref.
    readonly property var lyricsController: LyricsService.controller
    LyricsSubscription {
        id: lyricsSub
        active: root.visible && !root.reviveHold
    }

    // Watchdog: a wedged controller sits in "idle" with nothing pending even
    // though a track plays. Bouncing our subscription flips enabled false→true,
    // which makes the controller resume and re-request.
    property bool reviveHold: false
    Timer {
        id: reviveBounce
        interval: 400
        onTriggered: root.reviveHold = false
    }

    Timer {
        interval: 8000
        running: root.visible && !!root.presentation && root.lyricsWanted
                && root.lyricsState === "idle" && !reviveBounce.running
        onTriggered: {
            root.reviveHold = true;
            reviveBounce.restart();
        }
    }

    // Same position pump the dash player runs, so the seek bar advances
    // smoothly and pauses while the user drags it.
    Timer {
        interval: DashMetrics.mediaPositionPollInterval
        running: root.visible && mediaCtx.presentation?.playing === true && !mediaCtx.isSeeking
        repeat: true
        onTriggered: MprisController.refreshPosition(mediaCtx.activePlayer)
    }

    function formatDuration(seconds) {
        if (!isFinite(seconds) || seconds < 0)
            return "0:00";
        const value = Math.floor(seconds);
        if (value >= 3600)
            return Math.floor(value / 3600) + ":" + String(Math.floor(value / 60) % 60).padStart(2, "0") + ":" + String(value % 60).padStart(2, "0");
        return Math.floor(value / 60) + ":" + String(value % 60).padStart(2, "0");
    }

    // ------------------------------------------------------------ surfaces

    MouseArea {
        id: bgArea

        anchors.fill: parent
        hoverEnabled: true
        // Only the wheel lives on the background: clicks must land on the
        // actual controls, never on empty space at their row level.
        acceptedButtons: Qt.NoButton
        onWheel: wheel => {
            if (wheel.angleDelta.y === 0)
                return;
            wheel.accepted = true;
            root.adjustVolume((wheel.angleDelta.y > 0 ? 1 : -1) * AudioService.wheelVolumeStep);
        }
    }

    Column {
        id: contentColumn

        anchors.fill: parent
        anchors.margins: Theme.spacingM
        opacity: root.playerOpacity
        visible: !(root.autoHide && root.presentation === null)
        spacing: Theme.spacingM

        // The lyrics stage: the shell's own overlay, stripped of its card.
        Item {
            id: stage

            width: parent.width
            height: Math.max(0, parent.height - footer.implicitHeight - parent.spacing * 2)

            Loader {
                id: lyricStage

                anchors.fill: parent
                visible: root.lyricsWanted && root.lyricsShowable
                active: visible
                sourceComponent: LyricsOverlay {
                    // player stays null: sweep then follows the global media
                    // option, and no dash focus binding is attempted.
                    // lyrics: the shared controller keeps the overlay from
                    // subscribing/unsubscribing with its own visibility.
                    lyrics: root.lyricsController
                    backgroundColor: "transparent"
                    radius: 0
                }
            }

            StyledText {
                anchors.centerIn: parent
                visible: !root.presentation
                text: I18n.tr("Nothing playing")
                color: Theme.surfaceTextSecondary
                font.pixelSize: Theme.fontSizeXLarge
                horizontalAlignment: Text.AlignHCenter
            }
        }

        // Compact footer: track line, the island's expressive seek rail,
        // transport pills.
        Column {
            id: footer

            width: parent.width
            spacing: Theme.spacingXS

            Item {
                id: titleWrap

                width: titleRow.width
                height: titleText.implicitHeight
                anchors.horizontalCenter: parent.horizontalCenter
                visible: !!root.presentation

                Row {
                    id: titleRow

                    width: titleText.width + dashText.width + artistText.width + spacing * 2
                    anchors.centerIn: parent
                    spacing: Theme.spacingXS

                    ScrollingText {
                        id: titleText

                        width: Math.min(implicitTextWidth, contentColumn.width * 0.62)
                        text: root.presentation?.title ?? ""
                        color: MediaAccentService.readableHighlight
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Theme.fontWeightMedium
                        active: root.visible && !!root.presentation?.playing
                        loop: true
                        fadeEdges: true
                        pxPerMs: DashMetrics.mediaTextScrollSpeed / 1000
                        frameDriven: true
                    }

                    StyledText {
                        id: dashText

                        visible: !!root.presentation?.artist
                        text: "—"
                        color: Theme.surfaceTextSecondary
                        font.pixelSize: Theme.fontSizeMedium
                        anchors.verticalCenter: titleText.verticalCenter
                    }

                    ScrollingText {
                        id: artistText

                        width: Math.min(implicitTextWidth, contentColumn.width * 0.30)
                        text: root.presentation?.artist ?? ""
                        color: Theme.onSurfaceVariant
                        font.pixelSize: Theme.fontSizeMedium
                        active: root.visible && !!root.presentation?.playing
                        loop: true
                        fadeEdges: true
                        pxPerMs: DashMetrics.mediaTextScrollSpeed / 1000
                        frameDriven: true
                    }
                }

                // Clicks land only on the text line itself.
                MouseArea {
                    anchors.fill: titleRow
                    cursorShape: mediaCtx.activePlayer?.canTogglePlaying ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: if (mediaCtx.activePlayer?.canTogglePlaying)
                        mediaCtx.activePlayer.togglePlaying()
                }
            }

            Row {
                id: seekRow

                // Compact rail, not a full-width bar: capped width, centred.
                width: Math.min(parent.width, 360)
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.spacingS
                visible: !!root.presentation && (root.presentation?.length ?? 0) > 0

                MediaTimeLabel {
                    id: elapsedLabel

                    anchors.verticalCenter: seekbar.verticalCenter
                    text: root.formatDuration(seekbar.value * (root.presentation?.length ?? 0))
                    reserveText: durationLabel.text
                }

                // The expressive wave rail from the bento player: animated
                // wave line, spring handle, accent colours.
                MediaSeekbar {
                    id: seekbar

                    width: seekRow.width - elapsedLabel.width - durationLabel.width - seekRow.spacing * 2
                    height: DashMetrics.mediaSeekbarExpressiveHeight
                    player: mediaCtx
                    accentTrackColor: MediaAccentService.accentRail
                    waveLineWidth: DashMetrics.mediaSeekbarExpressiveLineWidth
                    waveAmplitude: DashMetrics.mediaSeekbarExpressiveAmplitude
                    wavelength: DashMetrics.mediaSeekbarExpressiveWavelength
                    showHandle: true
                    handleSize: DashMetrics.mediaSeekbarHandleSize
                    handleDragWidth: DashMetrics.mediaSeekbarHandleDragWidth
                    handleDragHeight: DashMetrics.mediaSeekbarHandleDragHeight
                    handleGap: DashMetrics.mediaSeekbarHandleGap
                }

                MediaTimeLabel {
                    id: durationLabel

                    anchors.verticalCenter: seekbar.verticalCenter
                    text: root.formatDuration(root.presentation?.length ?? 0)
                }
            }

            Row {
                id: transportRow

                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.spacingS
                opacity: root.presentation ? 1 : 0
                Behavior on opacity {
                    NumberAnimation {
                        duration: Theme.mediumDuration
                        easing.type: Theme.standardEasing
                    }
                }

                MediaTransportButton {
                    player: mediaCtx
                    mediaAction: "shuffle"
                    visible: root.showExtras && !!root.presentation
                    round: true
                    buttonSize: 34
                    iconSize: 16
                    variant: "tonal"
                    containerColor: MediaAccentService.accentContainer
                    contentColor: MediaAccentService.onAccentContainer
                }

                MediaTransportButton {
                    player: mediaCtx
                    mediaAction: "previous"
                    keepNavigation: true
                    round: true
                    buttonSize: 34
                    iconSize: 18
                    variant: "tonal"
                    containerColor: MediaAccentService.accentContainer
                    contentColor: MediaAccentService.onAccentContainer
                }

                MediaTransportButton {
                    player: mediaCtx
                    mediaAction: "play"
                    round: true
                    buttonSize: 44
                    iconSize: 22
                    iconFilled: true
                    variant: "tonal"
                    containerColor: MediaAccentService.accentSecondaryContainer
                    contentColor: MediaAccentService.onAccentSecondaryContainer
                }

                MediaTransportButton {
                    player: mediaCtx
                    mediaAction: "next"
                    keepNavigation: true
                    round: true
                    buttonSize: 34
                    iconSize: 18
                    variant: "tonal"
                    containerColor: MediaAccentService.accentContainer
                    contentColor: MediaAccentService.onAccentContainer
                }

                MediaTransportButton {
                    player: mediaCtx
                    mediaAction: "repeat"
                    visible: root.showExtras && !!root.presentation
                    round: true
                    buttonSize: 34
                    iconSize: 16
                    variant: "tonal"
                    containerColor: MediaAccentService.accentContainer
                    contentColor: MediaAccentService.onAccentContainer
                }
            }
        }
    }

    // Island keyboard behaviour, minus the dash plumbing: space, seek, volume,
    // mute, previous/next. Arrow keys reach us only when the overlay does not
    // consume them for its own line browsing.
    Keys.onPressed: event => {
        const player = mediaCtx.activePlayer;
        if (event.key === Qt.Key_Space) {
            if (player?.canTogglePlaying) {
                player.togglePlaying();
                event.accepted = true;
            }
        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_L) {
            if (player?.canSeek && mediaCtx.stableLength > 0) {
                player.position = Math.min(mediaCtx.stableLength - 1, player.position + 5);
                event.accepted = true;
            }
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_H) {
            if (player?.canSeek) {
                player.position = Math.max(0.1, player.position - 5);
                event.accepted = true;
            }
        } else if (event.key === Qt.Key_N) {
            MprisController.next();
            event.accepted = true;
        } else if (event.key === Qt.Key_P) {
            MprisController.previousOrRewind();
            event.accepted = true;
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_K) {
            root.adjustVolume(AudioService.wheelVolumeStep);
            event.accepted = true;
        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_J) {
            root.adjustVolume(-AudioService.wheelVolumeStep);
            event.accepted = true;
        } else if (event.key === Qt.Key_M) {
            root.toggleMute();
            event.accepted = true;
        }
    }
}
