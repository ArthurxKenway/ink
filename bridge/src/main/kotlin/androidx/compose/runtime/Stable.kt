// Stand-in for Jetpack Compose's marker annotation, which Mihon's FilterList carries.
package androidx.compose.runtime

@MustBeDocumented
@Target(AnnotationTarget.CLASS, AnnotationTarget.FUNCTION, AnnotationTarget.PROPERTY_GETTER, AnnotationTarget.PROPERTY)
@Retention(AnnotationRetention.BINARY)
annotation class Stable
