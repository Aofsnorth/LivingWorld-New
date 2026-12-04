# LivingWorld Java 26.3 sample data pack tick function
scoreboard players add #sample_state lw_sample_ticks 1
execute if score #sample_state lw_sample_ticks matches 200 run scoreboard players set #sample_state lw_sample_ticks 0
