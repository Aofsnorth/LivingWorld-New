import java.lang.instrument.ClassFileTransformer;
import java.lang.instrument.Instrumentation;
import java.nio.file.Path;
import java.security.ProtectionDomain;
import java.util.jar.JarFile;
import java.util.Set;
import java.util.Map;
import java.lang.classfile.ClassFile;
import java.lang.classfile.ClassTransform;
import java.lang.classfile.CodeTransform;
import java.lang.classfile.CodeBuilder;
import java.lang.classfile.CodeElement;
import java.lang.classfile.TypeKind;
import java.lang.classfile.instruction.ReturnInstruction;
import java.lang.constant.ClassDesc;
import java.lang.constant.MethodTypeDesc;
import static java.lang.constant.ConstantDescs.CD_Object;
import static java.lang.constant.ConstantDescs.CD_String;
import static java.lang.constant.ConstantDescs.CD_void;
import static java.lang.constant.ConstantDescs.CD_int;
import static java.lang.constant.ConstantDescs.CD_float;

/** Passive send-enqueue tracing of the official 26.3 server. No packet or game state mutation. */
public final class LivingWorldTraceAgent {
    private static final String LISTENER = "net/minecraft/server/network/ServerCommonPacketListenerImpl";
    private static final String GAME_LISTENER = "net/minecraft/server/network/ServerGamePacketListenerImpl";
    // Exact official 26.3 javap -p -s signatures; no inferred overloads.
    private static final Map<String, String> INPUT_METHODS = Map.of(
        "handleMovePlayer", "(Lnet/minecraft/network/protocol/game/ServerboundMovePlayerPacket;)V",
        "handlePlayerInput", "(Lnet/minecraft/network/protocol/game/ServerboundPlayerInputPacket;)V",
        "handleClientTickEnd", "(Lnet/minecraft/network/protocol/game/ServerboundClientTickEndPacket;)V",
        "handleAcceptTeleportPacket", "(Lnet/minecraft/network/protocol/game/ServerboundAcceptTeleportationPacket;)V",
        "handlePlayerAbilities", "(Lnet/minecraft/network/protocol/game/ServerboundPlayerAbilitiesPacket;)V"
    );
    private static final String PLAYER = "net/minecraft/server/level/ServerPlayer";
    private static final String ENTITY = "net/minecraft/world/entity/Entity";
    private static final String LIVING = "net/minecraft/world/entity/LivingEntity";
    private static final String BASE_PLAYER = "net/minecraft/world/entity/player/Player";
    private static final String HURT_DESC = "(Lnet/minecraft/server/level/ServerLevel;Lnet/minecraft/world/damagesource/DamageSource;F)Z";
    // Exact 26.3 declarations, including overrides that may not delegate.
    private static final Map<String, Map<String, String>> FIRE_METHODS = Map.of(
        ENTITY, Map.of("lavaIgnite", "()V", "igniteForSeconds", "(F)V", "igniteForTicks", "(I)V",
            "setRemainingFireTicks", "(I)V", "clearFire", "()V", "extinguishFire", "()V"),
        LIVING, Map.of("igniteForTicks", "(I)V", "hurtServer", HURT_DESC),
        BASE_PLAYER, Map.of("setRemainingFireTicks", "(I)V"),
        PLAYER, Map.of("hurtServer", HURT_DESC)
    );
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
                if (!LISTENER.equals(name) && !PLAYER.equals(name) && !EFFECT_COMMANDS.equals(name)
                        && !GAME_LISTENER.equals(name) && !FIRE_METHODS.containsKey(name)) return null;
                try {
                    ClassFile classFile = ClassFile.of();
                    var model = classFile.parse(bytes);
                    if (FIRE_METHODS.containsKey(name)) {
                        var methods = FIRE_METHODS.get(name);
                        for (var entry : methods.entrySet()) {
                            if (model.methods().stream().filter(m -> m.methodName().stringValue().equals(entry.getKey())
                                    && m.methodType().stringValue().equals(entry.getValue()) && m.code().isPresent()).count() != 1) {
                                throw new IllegalStateException("fire detail method not unique: " + name + "." + entry.getKey());
                            }
                        }
                        byte[] transformed = classFile.transformClass(model, ClassTransform.transformingMethods(
                            m -> m.methodType().stringValue().equals(methods.get(m.methodName().stringValue())),
                            (builder, element) -> {
                                if (element instanceof java.lang.classfile.CodeModel code) {
                                    String method = code.parent().orElseThrow().methodName().stringValue();
                                    builder.transformCode(code, fireDetail(name.substring(name.lastIndexOf('/') + 1)
                                        + "." + method, methods.get(method)));
                                } else builder.with(element);
                            }));
                        sink.getMethod("status", String.class).invoke(null, "FIRE_DETAIL_READY\t" + name);
                        if (!PLAYER.equals(name)) return transformed;
                        // Keep the existing ServerPlayer tick/doTick instrumentation.
                        model = classFile.parse(transformed);
                    }
                    if (GAME_LISTENER.equals(name)) {
                        for (var entry : INPUT_METHODS.entrySet()) {
                            if (model.methods().stream().filter(m -> m.methodName().stringValue().equals(entry.getKey())
                                    && m.methodType().stringValue().equals(entry.getValue())).count() != 1) {
                                throw new IllegalStateException("input method not unique: " + entry.getKey());
                            }
                        }
                        byte[] transformed = classFile.transformClass(model, ClassTransform.transformingMethods(
                            m -> m.methodType().stringValue().equals(INPUT_METHODS.get(m.methodName().stringValue())),
                            (builder, element) -> {
                                if (element instanceof java.lang.classfile.CodeModel code) {
                                    String method = code.parent().orElseThrow().methodName().stringValue();
                                    builder.transformCode(code, new CodeTransform() {
                                        private void record(CodeBuilder cb, String phase) {
                                            cb.aload(0).aload(1).ldc(method + ":" + phase).invokestatic(
                                                ClassDesc.of("LivingWorldTraceSink"), "recordInput",
                                                MethodTypeDesc.of(CD_void, CD_Object, CD_Object, CD_String));
                                        }
                                        @Override public void atStart(CodeBuilder cb) { record(cb, "before"); }
                                        @Override public void accept(CodeBuilder cb, CodeElement item) {
                                            if (item instanceof ReturnInstruction) record(cb, "after");
                                            cb.with(item);
                                        }
                                    });
                                } else builder.with(element);
                            }));
                        sink.getMethod("status", String.class).invoke(null, "INPUT_READY");
                        return transformed;
                    }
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

    private static CodeTransform fireDetail(String method, String descriptor) {
        return new CodeTransform() {
            private int sourceSlot, levelSlot, amountSlot, argumentSlot, resultSlot;

            @Override public void atStart(CodeBuilder cb) {
                if (descriptor.equals(HURT_DESC)) {
                    levelSlot = cb.allocateLocal(TypeKind.REFERENCE);
                    sourceSlot = cb.allocateLocal(TypeKind.REFERENCE);
                    amountSlot = cb.allocateLocal(TypeKind.FLOAT);
                    resultSlot = cb.allocateLocal(TypeKind.INT);
                    cb.aload(1).astore(levelSlot).aload(2).astore(sourceSlot).fload(3).fstore(amountSlot);
                    cb.iconst_m1().istore(resultSlot);
                } else if (descriptor.equals("(I)V")) {
                    argumentSlot = cb.allocateLocal(TypeKind.INT);
                    cb.iload(1).istore(argumentSlot);
                } else if (descriptor.equals("(F)V")) {
                    argumentSlot = cb.allocateLocal(TypeKind.FLOAT);
                    cb.fload(1).fstore(argumentSlot);
                }
                record(cb, "before");
            }

            private void record(CodeBuilder cb, String phase) {
                if (descriptor.equals(HURT_DESC)) {
                    cb.aload(0).aload(levelSlot).aload(sourceSlot).fload(amountSlot).ldc(method + ":" + phase)
                        .iload(resultSlot).invokestatic(ClassDesc.of("LivingWorldTraceSink"), "recordHurt",
                            MethodTypeDesc.of(CD_void, CD_Object, CD_Object, CD_Object, CD_float, CD_String, CD_int));
                } else if (descriptor.equals("(I)V")) {
                    cb.aload(0).iload(argumentSlot).ldc(method + ":" + phase)
                        .invokestatic(ClassDesc.of("LivingWorldTraceSink"), "recordFireTicks",
                            MethodTypeDesc.of(CD_void, CD_Object, CD_int, CD_String));
                } else if (descriptor.equals("(F)V")) {
                    cb.aload(0).fload(argumentSlot).ldc(method + ":" + phase)
                        .invokestatic(ClassDesc.of("LivingWorldTraceSink"), "recordFireSeconds",
                            MethodTypeDesc.of(CD_void, CD_Object, CD_float, CD_String));
                } else {
                    cb.aload(0).ldc(method + ":" + phase)
                        .invokestatic(ClassDesc.of("LivingWorldTraceSink"), "recordFire",
                            MethodTypeDesc.of(CD_void, CD_Object, CD_String));
                }
            }

            @Override public void accept(CodeBuilder cb, CodeElement element) {
                if (element instanceof ReturnInstruction) {
                    // Preserve the original IRETURN operand, do not replace it.
                    if (descriptor.equals(HURT_DESC)) cb.dup().istore(resultSlot);
                    record(cb, "after");
                }
                cb.with(element);
            }
        };
    }

}
