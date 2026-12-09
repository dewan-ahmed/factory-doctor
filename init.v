module main

import os

const generic_preset_template = $embed_file('examples/starter-generic.json')

struct InitOptions {
	preset       string = 'generic'
	output_path  string = 'factory-doctor.json'
	force        bool
	list_presets bool
}

fn parse_init_args(args []string) !InitOptions {
	mut preset := 'generic'
	mut output_path := 'factory-doctor.json'
	mut force := false
	mut list_presets := false
	mut index := 0
	for index < args.len {
		match args[index] {
			'--preset' {
				if index + 1 >= args.len {
					return error('--preset requires a preset name')
				}
				preset = args[index + 1]
				index += 2
			}
			'--output', '-o' {
				if index + 1 >= args.len {
					return error('${args[index]} requires a path')
				}
				output_path = args[index + 1]
				index += 2
			}
			'--force' {
				force = true
				index++
			}
			'--list-presets' {
				list_presets = true
				index++
			}
			else {
				return error('unknown option "${args[index]}"')
			}
		}
	}
	return InitOptions{
		preset:       preset
		output_path:  output_path
		force:        force
		list_presets: list_presets
	}
}

fn preset_content(name string) !string {
	return match name {
		'generic' { generic_preset_template.to_string() }
		else { error('unknown preset "${name}"; run "factory-doctor init --list-presets" to see available presets') }
	}
}

fn write_init_config(preset string, path string, force bool) ! {
	content := preset_content(preset)!
	if os.exists(path) && !force {
		return error('${path} already exists; use --force to overwrite it')
	}
	os.write_file(path, content)!
}

fn run_init_command(args []string) int {
	options := parse_init_args(args) or {
		eprintln('factory-doctor: ${err}')
		return 2
	}
	if options.list_presets {
		println('generic\tVendor-neutral preflight and post-flight starter config')
		return 0
	}
	write_init_config(options.preset, options.output_path, options.force) or {
		eprintln('factory-doctor: ${err}')
		return 2
	}
	println('wrote ${options.output_path} (preset: ${options.preset})')
	return 0
}
