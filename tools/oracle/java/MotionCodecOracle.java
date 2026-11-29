import io.netty.buffer.ByteBuf;
import io.netty.buffer.ByteBufUtil;
import io.netty.buffer.Unpooled;
import net.minecraft.network.LpVec3;
import net.minecraft.world.phys.Vec3;

/** Emits vectors encoded by the actual Minecraft 26.3 server codec. */
public final class MotionCodecOracle {
    public static void main(String[] args) {
        if (args.length % 3 != 0) throw new IllegalArgumentException("x y z triples required");
        for (int i = 0; i < args.length; i += 3) {
            ByteBuf buf = Unpooled.buffer();
            try {
                LpVec3.write(buf, new Vec3(Double.parseDouble(args[i]), Double.parseDouble(args[i+1]), Double.parseDouble(args[i+2])));
                System.out.println(ByteBufUtil.hexDump(buf));
            } finally { buf.release(); }
        }
    }
}
