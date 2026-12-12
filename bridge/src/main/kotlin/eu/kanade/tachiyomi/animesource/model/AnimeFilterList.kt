// From Aniyomi (https://github.com/aniyomiorg/aniyomi), Apache License 2.0.
// Modified for ink-bridge: dropped the Compose @Stable annotation.
package eu.kanade.tachiyomi.animesource.model


data class AnimeFilterList(val list: List<AnimeFilter<*>>) : List<AnimeFilter<*>> by list {

    constructor(vararg fs: AnimeFilter<*>) : this(if (fs.isNotEmpty()) fs.asList() else emptyList())

    override fun equals(other: Any?): Boolean {
        return false
    }

    override fun hashCode(): Int {
        return list.hashCode()
    }
}
