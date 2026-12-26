{pkgs, ...}: {
  environment.systemPackages = [
    # Sphinx doesn't find search_scorer.js when it builds Python's
    # documentation. Drop the override once pkgs.python3.doc builds again, see
    # CURRENT_WORKAROUNDS.md
    (pkgs.python3
      // {
        doc = pkgs.python3.doc.overrideAttrs (old: {
          postPatch =
            (old.postPatch or "")
            + ''
              substituteInPlace Doc/conf.py \
                --replace-fail "tools/static/search_scorer.js" "Doc/tools/static/search_scorer.js"
            '';
        });
      })
  ];
}
