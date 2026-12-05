import Config
config :mdex_native, syntax_highlighter: :syntect

# mdex writes its result to stdout, so log events must never land there: only
# warnings and errors are logged, and they go to stderr. rel/vm.args.eex does
# the same for the kernel while it boots; Elixir's Logger resets both when it
# starts, so they are repeated here.
config :logger, level: :warning
config :logger, :default_handler, config: [type: :standard_error]
