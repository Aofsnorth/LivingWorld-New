// Built-in Server Command Parser & RBAC-Guarded Dispatcher Facade.
namespace command;

import command.parser.parser;
import command.selector.selector;
import command.state.gamerule;
import command.state.advancement;
import command.state.recipe_book;
import command.state.registry;
import command.handlers.admin;
import command.handlers.world;
import command.handlers.world_blocks;
import command.handlers.player;
import command.handlers.player_meta;
import command.handlers.damage;
import command.state.parity_store;
import command.handlers.parity_player;
import command.handlers.parity_world;
import command.handlers.parity_ops;
import command.ext_commands;
import command.engine.dispatch;
