using FinanceCore
using Documenter
using DocumenterCodeBlocks

DocMeta.setdocmeta!(FinanceCore, :DocTestSetup, :(using FinanceCore); recursive = true)

makedocs(;
    modules = [FinanceCore],
    authors = "alecloudenback <alecloudenback@users.noreply.github.com> and contributors",
    repo = Remotes.GitHub("JuliaActuary", "FinanceCore.jl"),
    sitename = "FinanceCore.jl",
    format = Documenter.HTML(;
        prettyurls = get(ENV, "CI", "false") == "true",
        canonical = "https://docs.juliaactuary.org/FinanceCore/stable/",
        assets = String[]
    ),
    pages = [
        "Home" => "index.md",
        "Migration Guide" => "migration.md",
    ],
    plugins = [CodeBlocks()]
)

deploydocs(;
    repo = "github.com/JuliaActuary/FinanceCore.jl",
    devbranch = "main"
)
