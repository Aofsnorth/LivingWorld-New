// LivingWorld (Goose Edition) Master Test Runner
import std;
import lw from "../src";
import test_core;

fn main() {
    print("=== LivingWorld (Goose) Test Suite ===");
    test_core::run_all();
    print("=== ALL TESTS PASSED ===");
}
