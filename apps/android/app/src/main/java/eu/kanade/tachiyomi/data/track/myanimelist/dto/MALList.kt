package eu.kanade.tachiyomi.data.track.myanimelist.dto

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class MALListItem(
    @SerialName("num_chapters")
    val numChapters: Long,
    @SerialName("my_list_status")
    val myListStatus: MALListItemStatus?,
)

@Serializable
data class MALListItemStatus(
    @SerialName("is_rereading")
    val isRereading: Boolean,
    val status: String,
    @SerialName("num_chapters_read")
    val numChaptersRead: Double,
    val score: Int,
    @SerialName("start_date")
    val startDate: String?,
    @SerialName("finish_date")
    val finishDate: String?,
)

@Serializable
data class MALUserList(
    val data: List<MALUserListItem>,
    val paging: MALSearchPaging,
)

@Serializable
data class MALUserListItem(
    val node: MALUserListNode,
    @SerialName("list_status")
    val listStatus: MALListItemStatus,
)

@Serializable
data class MALUserListNode(
    val id: Long,
    val title: String,
    @SerialName("alternative_titles")
    val alternativeTitles: MALAlternativeTitles? = null,
    @SerialName("num_chapters")
    val numChapters: Long = 0,
    @SerialName("main_picture")
    val covers: MALMangaCovers? = null,
)
