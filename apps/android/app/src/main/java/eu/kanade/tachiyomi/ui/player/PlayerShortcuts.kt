package eu.kanade.tachiyomi.ui.player

import android.view.KeyEvent

/** Hardware keyboard actions (tablets, Chromebooks, DeX), the same set as the iPad player. */
enum class PlayerShortcut {
    PLAY_PAUSE,
    SEEK_BACK,
    SEEK_FORWARD,
    VOLUME_UP,
    VOLUME_DOWN,
    NEXT,
    PREVIOUS,
    FULLSCREEN,
    SUBTITLES,
    SKIP,
    SPEED_DOWN,
    SPEED_UP,
}

object PlayerShortcuts {

    /** The action for a key, or null to let the system handle it (volume keys, back, …). */
    fun action(keyCode: Int, shift: Boolean): PlayerShortcut? = when (keyCode) {
        KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_K, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> PlayerShortcut.PLAY_PAUSE
        KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_J -> PlayerShortcut.SEEK_BACK
        KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_L -> PlayerShortcut.SEEK_FORWARD
        KeyEvent.KEYCODE_DPAD_UP -> PlayerShortcut.VOLUME_UP
        KeyEvent.KEYCODE_DPAD_DOWN -> PlayerShortcut.VOLUME_DOWN
        KeyEvent.KEYCODE_N -> if (shift) PlayerShortcut.NEXT else null
        KeyEvent.KEYCODE_P -> if (shift) PlayerShortcut.PREVIOUS else null
        KeyEvent.KEYCODE_MEDIA_NEXT -> PlayerShortcut.NEXT
        KeyEvent.KEYCODE_MEDIA_PREVIOUS -> PlayerShortcut.PREVIOUS
        KeyEvent.KEYCODE_F -> PlayerShortcut.FULLSCREEN
        KeyEvent.KEYCODE_C -> PlayerShortcut.SUBTITLES
        KeyEvent.KEYCODE_S -> PlayerShortcut.SKIP
        KeyEvent.KEYCODE_LEFT_BRACKET -> PlayerShortcut.SPEED_DOWN
        KeyEvent.KEYCODE_RIGHT_BRACKET -> PlayerShortcut.SPEED_UP
        KeyEvent.KEYCODE_COMMA -> if (shift) PlayerShortcut.SPEED_DOWN else null
        KeyEvent.KEYCODE_PERIOD -> if (shift) PlayerShortcut.SPEED_UP else null
        else -> null
    }
}
