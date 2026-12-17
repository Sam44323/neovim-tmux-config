return {
  -- recognise .clar files
  {
    "AstroNvim/astrocore",
    opts = {
      filetypes = {
        extension = { clar = "clarity" },
      },
    },
  },
  -- enable the Clarinet language server
  {
    "AstroNvim/astrolsp",
    opts = {
      servers = { "clarinet" },
    },
  },
}
