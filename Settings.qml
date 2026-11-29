import QtQuick
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    pluginId: "desktopLyricsPlayer"

    SliderSetting {
        settingKey: "opacity"
        label: I18n.tr("Text and buttons opacity")
        description: I18n.tr("Transparency of the widget content")
        defaultValue: 100
        minimum: 20
        maximum: 100
        unit: "%"
    }

    ToggleSetting {
        settingKey: "showExtras"
        label: I18n.tr("Shuffle and repeat buttons")
        description: I18n.tr("Extra transport buttons next to track navigation")
        defaultValue: true
    }

    ToggleSetting {
        settingKey: "autoHide"
        label: I18n.tr("Hide when nothing is playing")
        description: I18n.tr("The widget disappears while no MPRIS player is running")
        defaultValue: false
    }
}
