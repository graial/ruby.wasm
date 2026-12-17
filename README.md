# graial/ruby.wasm: Release Bundles for the Internet Computer

> **This page is this fork's own, and is not intended for upstream at this time.** It is the
> one text on `release` that knows about the Internet Computer. Everything else on `release` builds any Target Triple
> with no line changed. For ruby.wasm itself, see
> [ruby/ruby.wasm](https://github.com/ruby/ruby.wasm).

This fork publishes **Release Bundles**: CRuby compiled for
`wasm32-unknown-icp` (an alias of `wasm32-unknown-wasip1`), with everything a
linker needs to turn it into a canister. A bundle is not a canister. The
[ruby_wasm_builder](https://gitlab.com/phrug/ruby_wasm_builder) links a bundle
into a **Base Module**, and the quickstarts below show how to deploy one.

## Which Build to choose

A Build is a Ruby minor release, a Profile and a Target Triple, as
`<ruby>-wasm32-unknown-icp-<profile>`.

| Choose | if your application |
| --- | --- |
| **`minimal`** | is plain Ruby: a Rack or Roda app, a counter, a JSON-free API. It has room to grow, and no C extensions at all. |
| **`full`** | needs a standard C extension (`json`, `psych`, `date`, `stringio`, `openssl`, `bigdecimal`…), as Rails does. Its code section is nearly full. |

Then the Ruby:

- **3.3** is in security maintenance until **31 March 2027**, and its bundles
  follow its newest patch release. Choose it while your dependencies need it.
- **4.0** is in normal maintenance. No 4.0 bundle is published yet.

Each bundle's Build Manifest lists the extensions it actually linked.

### What `full` leaves out

`full` means everything that fits under the code limit below, not everything
Ruby and OpenSSL offer. It isn't the same list as upstream's `full`, nor the
same on 3.3 and 4.0. From the bundles after `20261217.1`:

- **On both Rubies, OpenSSL is trimmed.** Gone: DH, DSA, 3DES and other old or
  regional ciphers, SLH-DSA, OCSP and timestamping. Still there: AES, RSA, the
  elliptic curves, Ed25519, X25519, ML-DSA and ML-KEM.
- **On both, the `openssl` gem is 4.1.0,** in place of the one Ruby carries.
- **4.0 has no `ripper`** (use `prism`, which is built in) and no `nkf`. It
  links `bigdecimal`, which Rails needs.

[`config/build-inputs.yml`](config/build-inputs.yml) is the list, and says why.

**Start from a quickstart:**

- [`phrug-icp-demo`](https://gitlab.com/phrug/phrug-icp-demo), whose
  `hello-ruby-on-icp/` project is a Ruby canister on `minimal`.
- [`phrug-icp-demo-rails`](https://gitlab.com/phrug/phrug-icp-demo-rails),
  Rails on `full` - stripped down (no DB, for instance).

## The size limits

IC canister accempt wasm module with code section **12 MiB** or less. Further partitioning by the Builder
provisions an additional 9MiB for Shipped libraries.

Latest measurements: ruby_wasm_builder **0.17.0** (Ruby 3.3.3, OpenSSL 3.2.0):

| | `minimal` | `full` |
| --- | --- | --- |
| Code section, of 12 MiB | 6,566,322 bytes, 52.2% | 11,802,408 bytes, **93.8%: 780,504 left** |
| Shipped library, of 9 MiB | 8,589,874 bytes | 8,899,019 bytes, **538,165 left** |
| C extensions linked | none | 26 |
| Boot (`ruby_init`), instructions | about 5.24 B | about 5.73 B |

## Branches

- **`main`** is exactly what is under review upstream as
  [ruby/ruby.wasm#653](https://github.com/ruby/ruby.wasm/pull/653): the
  `wasm32-unknown-icp` target.
- **`cut`** is temporary. Rehearsals are cut from it to prove that `full` fits
  the limits above with the latest security patches of Ruby and OpenSSL 3.5.
  Once proved, it is merged into `release` and kept as an example for upstream.
- **`release`** (the default branch) is what bundles are published from. It also
  holds the tooling that builds, captures, checks and publishes them, what each
  Build is given (`config/build-inputs.yml`), and this page. A bundle's
  `fork_commit` names the commit it was built from.

## Getting a bundle

Published release bundles are built for consumption by `ruby_wasm_builder`. It is avaialble to clone in case you want to try and build your own.

### A bundle of `head`, for trying Ruby's next release

`head` is `ruby/ruby`'s `master` branch, the tree under active development. To cut a release bundle against `head` (from your fork:

1. Open **Actions → Cut a Release Bundle → Run workflow**, on `release`.
2. Set `build_name` to `head-wasm32-unknown-icp-minimal` (or `-full`),
   `main_commit` to a commit of `cut`, `ordinal` to `1`, `reference` to `none`,
   and leave `publish` off. The run refuses `publish` for `head`.
3. When the run finishes, download the `bundle-head-wasm32-unknown-icp-…`
   artifact. The run's summary names the `ruby/ruby` commit it built.

The same steps, with a `reference` of `none`, give a Rehearsal of any Build.
