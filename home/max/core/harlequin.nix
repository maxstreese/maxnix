# Harlequin, with the adapters nixpkgs does not carry.
#
# `harlequin` is a SQL IDE in the terminal, and `hsql` its headless twin: one
# psql-like interface over every database it has an adapter for, with
# csv/json/parquet output, so an agent learns one tool rather than one per
# database. Both read connection profiles from
# ~/.config/harlequin/harlequin.toml, whose values may name environment
# variables (`password = "${PGPASSWORD}"`), so credentials come from `op run`
# rather than the file.
#
# DuckDB and SQLite are built in, and nixpkgs' harlequin already bundles the
# Postgres and BigQuery adapters. Trino and MySQL are packaged here from PyPI.
# An adapter is a plug-in found through Python entry points, so it has to sit
# in harlequin's own environment — installing it beside harlequin does
# nothing. Hence the override rather than two more home.packages entries.
#
# Both adapters pin their database client below what nixpkgs ships (trino
# <0.328, mysql-connector-python <10). The pins are relaxed rather than the
# clients downgraded; if a query ever fails inside the client, look here
# first. When nixpkgs gains either adapter, delete it from this file.
{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  py = pkgs.python3Packages;

  # The adapters' PyPI versions and sdist hashes, keyed by distribution name.
  # A JSON file rather than Nix so Renovate can maintain it: it bumps a
  # version through a regex manager, then scripts/renovate-pypi-rehash
  # rewrites the hashes to match (see renovate.jsonc).
  pins = builtins.fromJSON (builtins.readFile ./harlequin-adapters.json);
  fromPypi =
    name:
    pkgs.fetchPypi {
      pname = name;
      inherit (pins.${name}) version hash;
    };

  # nixpkgs' Trino client, minus one of its unit tests, which fails against
  # SQLAlchemy 2.1 and took every build of the machine with it when the lock
  # refresh of 2026-12-25 brought 2.1.10 (PR #125). The client's SQLAlchemy
  # dialect runs unquote_plus over the catalog and schema of a connection
  # URL because SQLAlchemy 2.0 left them url-encoded; 2.1 decodes them
  # itself, so a `+` is decoded twice and comes out as a space
  # (`assert 'ca t' == 'ca+t'`). Only that dialect is affected, and nothing
  # here goes through it: SQLAlchemy is in the client's test inputs, not in
  # its dependencies, and the adapter uses the DB-API. Listed in
  # docs/blocked.toml (trino-sqlalchemy-2-1).
  trino = py.trino-python-client.overridePythonAttrs (old: {
    disabledTests = (old.disabledTests or [ ]) ++ [
      "test_trino_connection_query_params_preserve_plus"
    ];
  });

  harlequin-trino = py.buildPythonPackage {
    pname = "harlequin-trino";
    inherit (pins.harlequin_trino) version;
    pyproject = true;

    src = fromPypi "harlequin_trino";

    build-system = [ py.poetry-core ];

    dependencies = [
      trino
      py.google-auth
      py.numpy
    ];

    pythonRelaxDeps = [ "trino" ];

    # harlequin requires its adapters and they require harlequin. As in
    # nixpkgs' harlequin-postgres, the cycle is cut here and closed by the
    # override below; the import check moves there too, since importing an
    # adapter imports harlequin.
    pythonRemoveDeps = [ "harlequin" ];
    doCheck = false;

    meta = {
      description = "Harlequin adapter for Trino";
      homepage = "https://github.com/tconbeer/harlequin-trino";
      license = pkgs.lib.licenses.mit;
    };
  };

  harlequin-mysql = py.buildPythonPackage {
    pname = "harlequin-mysql";
    inherit (pins.harlequin_mysql) version;
    pyproject = true;

    src = fromPypi "harlequin_mysql";

    build-system = [ py.hatchling ];

    # duckdb is a Python >= 3.14 requirement of the adapter, as in nixpkgs'
    # harlequin-postgres.
    dependencies = [
      py.mysql-connector
    ]
    ++ pkgs.lib.optional (py.pythonAtLeast "3.14") py.duckdb;

    pythonRelaxDeps = [ "mysql-connector-python" ];

    pythonRemoveDeps = [ "harlequin" ];
    doCheck = false;

    meta = {
      description = "Harlequin adapter for MySQL";
      homepage = "https://github.com/tconbeer/harlequin-mysql";
      license = pkgs.lib.licenses.mit;
    };
  };

  harlequin = pkgs.harlequin.overridePythonAttrs (old: {
    dependencies = old.dependencies ++ [
      harlequin-trino
      harlequin-mysql
    ];
    pythonImportsCheck = old.pythonImportsCheck ++ [
      "harlequin_trino"
      "harlequin_mysql"
    ];

    # Harlequin's own test suite is not run again here. This override only
    # adds two adapters to its environment, which that suite does not touch,
    # and nixpkgs' unmodified harlequin is on cache.nixos.org, so Hydra has
    # already run all of it on the same source. Re-running it cost about 2.5
    # minutes a build (1,935 tests) and made every build of the machine
    # depend on tests that wait on real clocks: on 2026-11-14 one of them,
    # an `hsql --timeout 0.1` case, failed on a busy runner and took the
    # closure-diff job with it, while the same derivation built in `checks`
    # beside it. The import check above still runs, and is what covers the
    # two adapters.
    doCheck = false;
  });
in
{
  home.packages = [ harlequin ];

  # The connection profiles. Their hosts and users are sops secrets, so the
  # file is rendered at activation by the system layer
  # (../../../hosts/t14s/secrets.nix) into /run/secrets, outside the store,
  # and only linked from here. Read-only as a result: change a profile there
  # and rebuild, not with `hsql --config init`.
  xdg.configFile."harlequin/config.toml" = lib.mkIf osConfig.maxnix.harlequin.profiles.enable {
    source = config.lib.file.mkOutOfStoreSymlink osConfig.sops.templates."harlequin.toml".path;
  };
}
