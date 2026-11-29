// LivingWorld CLI Tool: versioncheck — prints canonical LWVersion protocol matrix.
import std;
import lw from "../../src";
import lw.core.version;

fn main() {
    version::print_version_matrix(lw::LW_APP_VERSION, lw::LW_BUILD_DATE);
}
