package app.ink.bridge

import com.googlecode.d2j.Method
import com.googlecode.d2j.dex.Dex2jar
import com.googlecode.d2j.node.DexClassNode
import com.googlecode.d2j.node.DexCodeNode
import com.googlecode.d2j.node.DexFileNode
import com.googlecode.d2j.node.DexMethodNode
import com.googlecode.d2j.node.insn.MethodStmtNode
import com.googlecode.d2j.node.insn.Stmt2RNode
import com.googlecode.d2j.node.insn.TypeStmtNode
import com.googlecode.d2j.reader.BaseDexFileReader
import com.googlecode.d2j.reader.MultiDexFileReader
import com.googlecode.d2j.reader.Op
import com.googlecode.d2j.visitors.DexFileVisitor
import com.googlecode.d2j.dex.BaseDexExceptionHandler
import java.io.File

/** Converts the Dalvik code in an APK (or .cs3) to a JAR the JVM can verify and run. */
object DexToJar {
    fun convert(input: File, output: File) {
        Dex2jar.from(FixedReader(MultiDexFileReader.open(input.readBytes())))
            .withExceptionHandler(BaseDexExceptionHandler())
            .reUseReg(false)
            .topoLogicalSort()
            .skipDebug(true)
            .optimizeSynchronized(false)
            .printIR(false)
            .noCode(false)
            .skipExceptions(false)
            .dontSanitizeNames(true)
            // Dalvik code has no stack map frames; class files for Java 7+ need them to verify.
            .computeFrames(true)
            .to(output.toPath())
    }

    private class FixedReader(private val inner: BaseDexFileReader) : BaseDexFileReader by inner {
        override fun accept(visitor: DexFileVisitor) = accept(visitor, 0)

        override fun accept(visitor: DexFileVisitor, config: Int) {
            val file = DexFileNode()
            inner.accept(file, config)
            restoreConstructors(file)
            file.accept(visitor)
        }
    }

    /**
     * R8 removes constructors that only call their parent's, and has callers run the
     * parent's on the new object instead: `new-instance v, LFoo;` then
     * `invoke-direct {v}, Ljava/lang/Object;-><init>()`. A subclass's constructor skips
     * its parent's the same way. Android allows both; Java bytecode doesn't, and dex2jar
     * turns the first into `new Object()`, which fails to verify wherever a Foo is
     * expected. This puts the constructors back and calls them.
     */
    internal fun restoreConstructors(file: DexFileNode) {
        val classes = file.clzs.associateBy { it.className }
        for (cls in file.clzs) for (method in cls.methods.orEmpty().toList()) {
            val stmts = method.codeNode?.stmts ?: continue
            // Registers holding an object that is created but not constructed yet.
            val fresh = HashMap<Int, String>()
            for (i in stmts.indices) {
                val s = stmts[i]
                when {
                    s is TypeStmtNode && s.op == Op.NEW_INSTANCE -> fresh[s.a] = s.type
                    s is Stmt2RNode && s.op in MOVES -> fresh[s.b].let { if (it == null) fresh.remove(s.a) else fresh[s.a] = it }
                    s is MethodStmtNode && s.op in DIRECT && s.method.name == "<init>" -> {
                        // Not a new object: this constructor calling another of its class, or its parent's.
                        val type = fresh.remove(s.args[0])
                            ?: if (s.method.owner == cls.className) continue else cls.superClass
                        val ctor = constructor(classes, type, s.method)
                        if (ctor !== s.method) stmts[i] = MethodStmtNode(s.op, s.args, ctor)
                    }
                }
            }
        }
    }

    /**
     * The constructor of [type] that stands for [called], one of an ancestor's; added if
     * R8 removed it. One that is still there is right too: R8 copied the rest of its body
     * to after the call, so that runs again with the same result.
     */
    private fun constructor(classes: Map<String, DexClassNode>, type: String?, called: Method): Method {
        if (type == null || type == called.owner) return called
        val target = classes[type] ?: return called // from a library, so nothing was removed
        val ctor = Method(type, "<init>", called.proto)
        if (target.methods.orEmpty().any { it.method.name == "<init>" && it.method.desc == ctor.desc }) return ctor
        // `this`, then the parameters; long and double take two registers.
        val registers = 1 + ctor.parameterTypes.fold(0) { n, t -> n + if (t == "J" || t == "D") 2 else 1 }
        val node = DexMethodNode(ACC_PUBLIC or ACC_CONSTRUCTOR, ctor)
        node.codeNode = DexCodeNode().apply {
            visitRegister(registers)
            visitMethodStmt(Op.INVOKE_DIRECT_RANGE, IntArray(registers) { it }, constructor(classes, target.superClass, called))
            visitStmt0R(Op.RETURN_VOID)
        }
        if (target.methods == null) target.methods = ArrayList()
        target.methods.add(node)
        return ctor
    }

    private val MOVES = setOf(Op.MOVE_OBJECT, Op.MOVE_OBJECT_FROM16, Op.MOVE_OBJECT_16)
    private val DIRECT = setOf(Op.INVOKE_DIRECT, Op.INVOKE_DIRECT_RANGE)
    private const val ACC_PUBLIC = 0x1
    private const val ACC_CONSTRUCTOR = 0x10000
}
