// From https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0

sealed class Video

data class VideoUrl(val url: String) : Video()
