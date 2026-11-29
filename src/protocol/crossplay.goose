// Cross-edition synchronization bridge: fans out block updates, chat, time,
// weather, relit chunks, sounds, cracks, explosions, mobs, drops, XP, and player
// movement natively across both Java TCP (777) and Bedrock UDP/RakNet (2225) sessions.
namespace crossplay;

import protocol.crossplay.blocks;
import protocol.crossplay.entities;
import protocol.crossplay.players;
import protocol.crossplay.chat_commands;
import protocol.crossplay.sync;
