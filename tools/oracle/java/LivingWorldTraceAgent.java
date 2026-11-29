import java.lang.instrument.ClassFileTransformer;
import java.lang.instrument.Instrumentation;
import java.nio.file.Path;
import java.security.ProtectionDomain;
import java.util.jar.JarFile;
import java.util.Set;
import java.lang.classfile.ClassFile;
import java.lang.classfile.ClassTransform;
import java.lang.classfile.CodeTransform;
import java.lang.classfile.CodeBuilder;
import java.lang.classfile.CodeElement;
import java.lang.classfile.instruction.ReturnInstruction;
import java.lang.constant.ClassDesc;
import java.lang.constant.MethodTypeDesc;
import static java.lang.constant.ConstantDescs.CD_Object;
import static java.lang.constant.ConstantDescs.CD_String;
import static java.lang.constant.ConstantDescs.CD_void;

/** Passive send-enqueue tracing of the official 26.3 server. No packet or game state mutation. */
public final class LivingWorldTraceAgent {
    private static final String LISTENER = "net/minecraft/server/network/ServerCommonPacketListenerImpl";
    private static final String PLAYER = "net/minecraft/server/level/ServerPlayer";
    private static final String EFFECT_COMMANDS = "net/minecraft/server/commands/EffectCommands";
    private static final String GIVE_EFFECT_DESC = "(Lnet/minecraft/commands/CommandSourceStack;Ljava/util/Collection;Lnet/minecraft/core/Holder;Ljava/lang/Integer;IZ)I";
    private static final String SEND_DESC = "(Lnet/minecraft/network/protocol/Packet;Lio/netty/channel/ChannelFutureListener;)V";
    public static void premain(String output, Instrumentation instrumentation) throws Exception {
        // Mojang's bundler uses a loader whose parent cannot see agent classes.
        // Put only the JDK-only sink on the bootstrap search path.
        Path agentPath = Path.of(LivingWorldTraceAgent.class.getProtectionDomain().getCodeSource().getLocation().toURI());
        instrumentation.appendToBootstrapClassLoaderSearch(new JarFile(agentPath.resolveSibling("tick-sink.jar").toFile()));
        Class<?> sink = Class.forName("LivingWorldTraceSink", true, null);
        sink.getMethod("init", String.class).invoke(null, output);
        instrumentation.addTransformer(new ClassFileTransformer() {
            @Override
            public byte[] transform(Module module, ClassLoader loader, String name,
                                    Class<?> redef, ProtectionDomain domain, byte[] bytes) {
                if (!LISTENER.equals(name) && !PLAYER.equals(name) && !EFFECT_COMMANDS.equals(name)) return null;
                try {
                    ClassFile classFile = ClassFile.of();
                    var model = classFile.parse(bytes);
                    if (EFFECT_COMMANDS.equals(name)) {
                        var matches = model.methods().stream().filter(m -> m.methodName().stringValue().equals("giveEffect")
                            && m.methodType().stringValue().equals(GIVE_EFFECT_DESC)).count();
                        if (matches != 1) throw new IllegalStateException("effect command method not unique");
                        byte[] transformed = classFile.transformClass(model, ClassTransform.transformingMethodBodies(
                            m -> m.methodName().stringValue().equals("giveEffect")
                                && m.methodType().stringValue().equals(GIVE_EFFECT_DESC),
                            new CodeTransform() {
                                private void record(CodeBuilder cb, String phase) {
                                    cb.aload(0).aload(1).aload(2).ldc(phase).invokestatic(ClassDesc.of("LivingWorldTraceSink"),
                                        "recordEffectCommand", MethodTypeDesc.of(CD_void, CD_Object, CD_Object, CD_Object, CD_String));
                                }
                                @Override public void atStart(CodeBuilder cb) { record(cb, "before"); }
                                @Override public void accept(CodeBuilder cb, CodeElement item) {
                                    if (item instanceof ReturnInstruction) record(cb, "after");
                                    cb.with(item);
                                }
                            }));
                        sink.getMethod("status", String.class).invoke(null, "EFFECT_COMMAND_READY");
                        return transformed;
                    }
                    if (PLAYER.equals(name)) {
                        for (String phase : new String[]{"tick", "doTick"}) {
                            if (model.methods().stream().filter(m -> m.methodName().stringValue().equals(phase)
                                    && m.methodType().stringValue().equals("()V")).count() != 1) {
                                throw new IllegalStateException("player tick method not unique: " + phase);
                            }
                        }
                        byte[] transformed = classFile.transformClass(model, ClassTransform.transformingMethods(
                            m -> Set.of("tick", "doTick").contains(m.methodName().stringValue())
                                && m.methodType().stringValue().equals("()V"),
                            (builder, element) -> {
                                if (element instanceof java.lang.classfile.CodeModel code) {
                                    String phase = code.parent().orElseThrow().methodName().stringValue();
                                    builder.transformCode(code, new CodeTransform() {
                                        private void record(CodeBuilder cb, String when) {
                                            cb.aload(0).ldc(phase + ":" + when).invokestatic(ClassDesc.of("LivingWorldTraceSink"),
                                                "recordState", MethodTypeDesc.of(CD_void, CD_Object, CD_String));
                                        }
                                        @Override public void atStart(CodeBuilder cb) { record(cb, "before"); }
                                        @Override public void accept(CodeBuilder cb, CodeElement item) {
                                            if (item instanceof ReturnInstruction) record(cb, "after");
                                            cb.with(item);
                                        }
                                    });
                                } else builder.with(element);
                            }));
                        sink.getMethod("status", String.class).invoke(null, "PLAYER_READY");
                        return transformed;
                    }
                    var matches = model.methods().stream().filter(m -> m.methodName().stringValue().equals("send")
                            && m.methodType().stringValue().equals(SEND_DESC)).count();
                    if (matches != 1) throw new IllegalStateException("target send overload not unique");
                    byte[] transformed = classFile.transformClass(model, ClassTransform.transformingMethodBodies(
                            m -> m.methodName().stringValue().equals("send") && m.methodType().stringValue().equals(SEND_DESC),
                            new CodeTransform() {
                        @Override
                        public void atStart(CodeBuilder builder) {
                            builder.aload(0).aload(1).invokestatic(ClassDesc.of("LivingWorldTraceSink"),
                                    "record", MethodTypeDesc.of(CD_void, CD_Object, CD_Object));
                        }
                        @Override
                        public void accept(CodeBuilder builder, CodeElement element) {
                            builder.with(element);
                        }
                    }));
                    sink.getMethod("status", String.class).invoke(null, "READY");
                    return transformed;
                } catch (Throwable ex) {
                    try { sink.getMethod("status", String.class).invoke(null, "ERROR\t" + ex); }
                    catch (ReflectiveOperationException nested) { nested.printStackTrace(); }
                    return null;
                }
            }
        });
    }

}
