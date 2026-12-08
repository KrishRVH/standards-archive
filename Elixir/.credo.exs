%{
  configs: [
    %{
      name: "default",
      strict: true,
      files: %{
        included: [
          "lib/",
          "test/",
          "config/",
          "mix.exs",
          "apps/*/lib/",
          "apps/*/test/",
          "apps/*/config/",
          "apps/*/mix.exs"
        ],
        excluded: ["_build/", "deps/"]
      },
      checks: [
        {Credo.Check.Readability.MaxLineLength, max_length: 120}
      ]
    }
  ]
}
