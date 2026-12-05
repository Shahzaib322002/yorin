// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.util

import rx.Observable
import tachiyomi.core.common.util.lang.awaitSingle as coreAwaitSingle

suspend fun <T> Observable<T>.awaitSingle(): T = coreAwaitSingle()
