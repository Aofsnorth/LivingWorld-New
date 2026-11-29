// LivingWorld CLI Tool: regdump — prints canonical Java 26.3 & Bedrock 2225 registry counts.
import std;
import lw from "../../src";
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.protocol.blockconv;

fn main() {
    print("LivingWorld Registry Dump (Java 26.3 / Bedrock 26.66 Protocol 2225)");
    print("  Java block states:      ", blocks::state_count());
    print("  Java block names:       ", blocks::name_count());
    print("  Java items:             ", item::count());
    print("  Bedrock runtime states: ", blockconv::bedrock_rid_count());
    print("  Bedrock custom blocks:  ", blockconv::custom_blocks_len(), " bytes");
    print("  Bedrock item registry:  ", blockconv::item_registry_len(), " bytes");
    print("  SteelMC available:      ", blocks::steel_available());
}
