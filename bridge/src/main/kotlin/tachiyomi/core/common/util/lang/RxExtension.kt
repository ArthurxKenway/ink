// Mihon keeps this helper in tachiyomi.core.common; the bridge's own copy lives in eu.kanade.tachiyomi.util.
package tachiyomi.core.common.util.lang

import eu.kanade.tachiyomi.util.awaitSingle as bridgeAwaitSingle
import rx.Observable

suspend fun <T> Observable<T>.awaitSingle(): T = bridgeAwaitSingle()
