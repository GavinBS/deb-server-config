require("git"):setup({
	order = 1500,
})

require("githead"):setup()

require("relative-motions"):setup({
	show_numbers = "relative",
	show_motion = true,
	only_motions = false,
})
