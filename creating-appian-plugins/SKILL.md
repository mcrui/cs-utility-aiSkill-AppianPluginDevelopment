---
name: creating-appian-plugins
description: Use when building, scaffolding, or setting up the build for an Appian plug-in — smart services, expression functions, connected systems, integrations, custom data types, servlets, or SAIL component plug-ins — including appian-plugin.xml descriptors, the Appian Plug-in SDK, Gradle setup, META-INF/lib packaging, the local JDK 17 build environment, and fixing plug-in CI pipeline failures (Java version, Spotless, Checkstyle, SonarQube).
---

# Creating Appian Plug-ins

Appian plug-ins are OSGi bundles. Most are a **JAR** with `appian-plugin.xml` at its root. SAIL UI components are a **different artifact entirely**. Getting the packaging contract wrong produces a JAR that builds cleanly, deploys silently, and does nothing.

The official Appian docs describe an **Eclipse click-through workflow**, not a command-line build. There is no authoritative Gradle recipe published. `references/build.gradle` in this skill is a working one — start from it rather than deriving your own.

## Step 0: The standard local environment

Build and check every plug-in on **Eclipse Temurin 17 at `~/.jdks/temurin-17`**. Two scripts in
this skill set it up and use it; any agent on any machine can recreate the environment by running
them, with no admin rights and no installer.

| Script | Does |
|---|---|
| `scripts/ensure-jdk17.sh` | Downloads Temurin 17 from the Adoptium API into `~/.jdks/temurin-17` if missing, verifies its SHA-256, prints the path. Idempotent. |
| `scripts/plugin-ci-check.sh [repo]` | Runs what the internal GitLab pipeline runs (`build`, `checkstyleMain checkstyleTest`, `sonarqube --dry-run`) on that JDK, prints `java -version` and Gradle's JVM lines first, checks the `org.sonarqube` plug-in is 5.0+, ends with a PASS/FAIL summary. |

Run `plugin-ci-check.sh` before opening or updating a merge request. Its first lines (`java -version`
and Gradle's JVM line) are the evidence to show a reviewer that the build ran on Java 17. Gradle 7.x
prints it as `JVM: 17.x`; Gradle 8 and later print `Launcher JVM: 17.x` and `Daemon JVM:` instead.
That line is the JVM Gradle itself ran on, which is what plug-ins like Spotless load into.

**What the script cannot prove.** `sonarqube --dry-run` only shows the task exists: it does not
scan or contact the server. The script also checks the declared `org.sonarqube` version, because a
3.x plug-in passes the dry run and still fails in CI. The Lint, CVE, licence, Plugin Review and
Publish jobs are not run locally at all.

**Why 17 and not the machine's default JDK:**

- The Appian SDK (26.x) is Java 17 bytecode, and the CI image `voltron17` is Java 17.
- **Gradle 7.3.x, which older plug-in repos pin in `gradle-wrapper.properties`, only runs on Java 8–17.** On
  JDK 20 or 25 it fails before any task runs. A machine whose `JAVA_HOME` is a newer JDK cannot
  build those repos at all.
- **Spotless 8.x and later need Gradle to run on Java 17+.** On Java 11 the build fails while
  configuring the project (see Common mistakes for the error text).

**Do not change the system `JAVA_HOME` or `PATH`.** Other tools on the machine depend on them. Set
JDK 17 for one process only — the scripts do this themselves. By hand:

```bash
# Git Bash (also what Claude Code's "!" prompt runs, even on Windows)
export JAVA_HOME="$HOME/.jdks/temurin-17" PATH="$HOME/.jdks/temurin-17/bin:$PATH"
```
```powershell
# PowerShell, current window only
$env:JAVA_HOME="$HOME\.jdks\temurin-17"; $env:Path="$env:JAVA_HOME\bin;$env:Path"
```

New plug-ins started from `references/build.gradle` (Gradle 9 + a Java 17 toolchain) build on any
`JAVA_HOME`, because Gradle fetches JDK 17 for compilation itself. The fixed JDK 17 matters most for
older repos that pin Gradle 7.x and set `sourceCompatibility` instead of a toolchain.

To mirror CI exactly, run the image: `docker run --rm -v "$PWD:/w" -w /w
registry.gitlab.appian-stratus.com/appian/prod/connected-system-plugins-infrastructure/voltron17:stable
./gradlew build` (needs `docker login registry.gitlab.appian-stratus.com`). Its base is
`eclipse-temurin:17-jdk`, the same JDK the scripts install.

## Step 1: Confirm the SDK exists before anything else

**The Maven Central search index does not list the Appian Plug-in SDK.** A groupId search returns only the two `connected-systems-*` artifacts. The SDK is nonetheless published — it is only visible at the direct repository path.

```bash
curl -s https://repo1.maven.org/maven2/com/appian/appian-plug-in-sdk/maven-metadata.xml
```

At the time of writing this returns exactly one version: **26.3**. There is no 25.x or 24.x coordinate. If you need an older SDK, get it from `<APPIAN_HOME>/_admin/sdk/appian-plug-in-sdk.jar` on a server install.

### Compile dependencies by module type

The SDK jar is smaller than it looks: it contains **zero** `javax.servlet` and **zero**
`javax.xml.bind` classes. Those are not optional extras — without them the module does not compile.
All are container-provided at runtime, so all are `compileOnly`.

| Building | Also needs |
|---|---|
| Smart service, expression function | `com.appian:appian-plug-in-sdk:26.3` |
| Servlet | + `javax.servlet:javax.servlet-api:3.1.0` |
| Custom data type | + `javax.xml.bind:jaxb-api:2.3.1` (removed from the JDK in Java 11) |
| Connected system / integration | `com.appian:connected-systems-core:1.10.0` **and** `com.appian:connected-systems-client:1.4.0` |

For connected systems you need **both** artifacts, and the split is counter-intuitive: `-core` holds
only interfaces (`com.appian.connectedsystems.templateframework.sdk.*`), while every `Simple*` base
class you actually extend lives in `-client` (`com.appian.connectedsystems.simplified.sdk.*`).
Despite its name `-client` contains no HTTP client — bring your own and bundle it.

**Never write a stub of an SDK class to make compilation proceed.** A stubbed `AppianServlet` or `AppianSmartService` compiles and then fails at class-load time on the server, because the real class is supplied by the container. If you cannot resolve the SDK, stop and say so — do not route around it.

## Step 2: Pick the artifact

| Building | Descriptor | Root element | Artifact |
|---|---|---|---|
| Smart service, function, servlet, data type, connected system, integration | `appian-plugin.xml` | `<appian-plugin>` | **`.jar`** |
| SAIL UI component | `appian-component-plugin.xml` | `<appian-component-plugin>` | **`.zip`** |

A SAIL component plug-in contains **no Java at all** — HTML, JS and CSS only, in `<rule-name>/v<major>/`. It is not a module you add to `appian-plugin.xml`; there is no `<component>` element there. See `references/component-plugins.md`.

Appian's own guidance: prefer the built-in **web content component** over writing a component plug-in unless you need bi-directional interaction with the interface.

One `appian-plugin.xml` holds **many module types together** — functions, enumerations, smart services, servlets and data types all coexist in a single descriptor and a single JAR. Do not split into multiple plug-ins out of caution.

## Step 3: The packaging contract

```
myplugin.jar
├── appian-plugin.xml          ← MUST be at the JAR root. Absent = silently ignored, no error.
├── com/yourco/...             ← your classes
├── com/yourco/....properties  ← i18n bundles, beside the classes
└── META-INF/lib/*.jar         ← every third-party runtime dependency, as nested JARs
```

- Third-party libraries go in `META-INF/lib/` as **whole JARs**. A flat shaded/fat JAR is not the Appian convention.
- The SDK itself must be `compileOnly` — bundling it duplicates every `com.appiancorp.*` class against the container's own and causes `LinkageError`.
- Bump `<version>` in `appian-plugin.xml` on every release. **Custom data type changes do not take effect without a version bump.**

### What to bundle and what not to

| Packages | Rule |
|---|---|
| `com.appian.*`, `com.appiancorp.*`, `javax.servlet.*`, JDBC drivers, `com.atlassian.*` | Container-provided — **do not bundle** |
| Guava, Apache Commons (io/lang/collections/logging/…), Log4j, SLF4J, DOM4J, JDOM, JSON libs | *Deprecated*-provided — **do bundle**, to pin your own version |
| Everything else (Jackson, Gson, PDFBox, ZXing, HttpClient…) | **Bundle** |

The middle row is the counter-intuitive one and is easy to get backwards. Those libraries are still on the container classpath, but relying on that means your plug-in silently changes behaviour when Appian upgrades its copy.

## Step 4: Compile target

**Java 17.** Not a guess — every class in `appian-plug-in-sdk-26.3.jar` is bytecode major version 61. Exceeding it throws `UnsupportedClassVersionError` at deploy or first invocation. (The two `connected-systems-*` artifacts are major 52 / Java 8, so they impose no additional ceiling.)

If `JAVA_HOME` is a newer JDK, do not fight it — declare a Gradle toolchain. This also catches
accidental use of post-17 APIs, which `sourceCompatibility` alone does not.

```groovy
// build.gradle
java { toolchain { languageVersion = JavaLanguageVersion.of(17) } }
```

```groovy
// settings.gradle — REQUIRED, not optional
plugins { id 'org.gradle.toolchains.foojay-resolver-convention' version '1.0.0' }
rootProject.name = 'my-appian-plugin'
```

**Gradle cannot download a JDK without a toolchain repository.** Omit the foojay plugin and the build
works only where a JDK 17 already exists — it then fails on a colleague's machine or in CI with
`No matching toolchains found`, and hard-fails everywhere on Gradle 10. Because it succeeds locally,
this is invisible to whoever wrote it. Verify with `--warning-mode all`: if you see
"installed via auto-provisioning without toolchain repositories", the plugin is missing.

Expect ~100 `warning: unknown enum constant Data.K_CONTENT` messages on every compile. The SDK jar
references a class it does not ship. Harmless, unavoidable, not a broken dependency.

## Quick reference — descriptor modules

| Module | Element | Java contract |
|---|---|---|
| Function category | `<function-category key= name=>` + `<i18n-bundle>` | referenced by `@Category("key")` on the function class |
| Expression function | `<function key= class=/>` | `@Function` method; class annotated with a category annotation |
| Smart service | `<smart-service name= key= class=/>` | extends `AppianSmartService` |
| Dropdown values | `<enumeration key= type=>` + `<items>` | referenced by `@Input(enumeration="key")` |
| Data type | `<datatype key= name=>` + `<class>`/`<package>` | `@XmlType`; **`javax.xml.bind`, not `jakarta.*`** |
| Servlet | `<servlet name= key= class=>` + `<url-pattern>` | extends `AppianServlet` (`javax.servlet`) |
| Connected system | `<connected-system-template>` nesting `<integration-template>` | extends `SimpleConnectedSystemTemplate` / `SimpleIntegrationTemplate` |

Full attribute detail, i18n rules and working code: `references/module-reference.md`, `references/java-patterns.md`.

Function categories can come from **either** a `<function-category>` element in the descriptor **or** Java annotations (`@Category`, `@AppianScriptingFunctionsCategory`). The descriptor element accepts an `<i18n-bundle>` child for the category label; the annotation approach requires no XML. Both are valid — use the descriptor when you want explicit i18n control, use annotations for simplicity. See `references/module-reference.md` for the XML shape.

## Common mistakes

| Mistake | Result |
|---|---|
| Stubbing an SDK class to get past a resolution failure | Compiles; `NoClassDefFoundError`/`LinkageError` on the server |
| `appian-plugin.xml` under `META-INF/` or in a package dir | Plug-in **silently ignored** — no error anywhere |
| SDK on `implementation` instead of `compileOnly` | SDK bundled into `META-INF/lib`, class conflicts |
| Loose `.class` files instead of nested JARs in `META-INF/lib` | Dependencies not on the bundle classpath |
| Shipping the whole `runtimeClasspath` unfiltered | Compile-only annotation jars (`error_prone_annotations`) bundled |
| Forgetting to bump `<version>` | CDT changes don't take effect; upgrade may be ignored |
| Putting business logic inside the smart service class | Untestable — SDK types cannot be instantiated in unit tests |
| Listing output fields in a smart service's `@Order` | Rejected in review — `@Order` is for input parameters only |
| `validate()` checking only required inputs | Invalid optional ids (e.g. `DestinationFolder <= 0`) pass design-time validation and fail at runtime — check every non-null id input |
| Reusing output fields across `run()` invocations | Stale values leak; instances are reused — reset every output at the top of `run()` |
| Choosing the release version from git history alone | AppMarket rejects a version not higher than the one already published, and the repo may not record it (e.g. repo at 1.3.0, AppMarket at 1.3.1). Ask for or check the current AppMarket version first; a new feature is a minor bump above it |
| Editing CRLF files (descriptor, `.gradle`, XML) with Git Bash `sed -i` on Windows | Line endings are silently rewritten to LF and `spotlessXmlCheck` fails the build. Use an editor/Edit tool that preserves endings, and check with `file <path>` |
| Treating Spotless `Cannot add a configuration with name 'spotless-…'` as a code problem | It is a stale Gradle daemon. Run `./gradlew --stop`, then rebuild |
| Opening an MR on an internal plug-in repo whose `build.gradle` lacks a task the shared pipeline calls | `Task 'checkstyleMain' not found in root project` in CI. The job runs only on MR pipelines, so the branch looked green. See **Step 5** |
| `git show <rev>:<path>` (or any `rev:path` argument) in Git Bash on Windows | MSYS path conversion mangles it (`dev\master;.gitlab-ci.yml`: unknown revision). Prefix the command with `MSYS_NO_PATHCONV=1` |
| Reading `No matching variant of com.diffplug.spotless:spotless-plugin-gradle:8.0.0 ... compatible with Java 17 and the consumer needed ... Java 11` as "downgrade Spotless" | It means **Gradle ran on Java 11**. The `org.gradle.plugin.api-version '7.3.3'` in the same message is the *Gradle* version, not a Spotless version (there is no Spotless 7.3.3; the last Java 11 release is 7.2.1). Downgrading does not help a Java 17 SDK plug-in anyway: the 26.x SDK is Java 17 bytecode, so compilation fails on 11 next. Run Gradle on JDK 17 (Step 0) |
| Building a Gradle 7.x repo with `JAVA_HOME` on JDK 20+ | Gradle fails before running any task. Use the Step 0 JDK 17, not a newer one |
| Adding or removing a smart service parameter after first deploy | `IncompatibleSmartServiceRegistrationException` — Appian permanently pins parameter count to `<package>.<key>` at first deploy. A version bump does not lift this. Register a **new key** instead. |

## Verifying without a server

You usually cannot deploy locally. Verify what you can mechanically. `references/build.gradle`
implements checks 1–3; add 4 and 5 yourself when the plug-in has those module types.

1. `appian-plugin.xml` is at the JAR root and its `<version>` matches the build.
2. No class in the JAR **or in any nested `META-INF/lib` JAR** exceeds bytecode major 61.
3. Neither SDK is present in `META-INF/lib`.
4. The descriptor is well-formed XML and every `class=` attribute names a class actually in the JAR.
5. For a component plug-in: manifest at the ZIP root, and every `rule-name`/`v<major>` folder holds
   its `html-entry-point` and its `_en_US.properties`.

When writing your own verifier tasks in Groovy, make each one assert it examined a non-zero number of
entries. A check that silently matches nothing reports OK and proves nothing — `Set<String>.contains(GString)`
is always false, which is an easy way to build a verifier that can never fail.

After deploying, confirm in the Admin Console plug-ins list, or tail the app server log for
`AppianOsgiPlugin - Successfully installed Plug-in`.

## Known ambiguity — ship both

Function i18n bundles: the docs name the file after the *category class*; working plug-ins in the
field name it after the *function key*. This could not be settled without a live server, so **ship
both filenames with identical contents** rather than guessing and re-deploying:

```
com/yourco/plugin/zipFileSize.properties           + _en_US variant
com/yourco/plugin/ZipFileSizeFunction.properties   + _en_US variant
```

It costs about a kilobyte and removes a coin flip. Both spellings agree that property keys use the
**lowercased** function name while parameter names keep camelCase:

```properties
function.zipfilesize.description=Returns the compressed size in bytes.
function.zipfilesize.param.documentId.description=The document to measure.
```

## Step 5: Delivering to Appian's internal plug-in repos (GitLab)

Internal plug-ins live in two GitLab groups. Work branches are pushed to `appian/dev/<repo>`, and the
merge request targets `appian/prod/<repo>`. The `.gitlab-ci.yml` includes the shared pipeline from
`appian/prod/connected-system-plugins-infrastructure` (`plugin-repo-release-pipeline/*.yml`, ref
`stable`). That pipeline calls fixed Gradle task names, so **`build.gradle` must define every one of
them**. Nothing checks this until a job runs.

| CI job | When it runs | Runs | `build.gradle` needs |
|---|---|---|---|
| Lint dev | MR | `python3 /scripts/lint_version.py` | a version bump in `appian-plugin.xml` |
| Build dev | MR | `gw build` | — |
| Test dev | MR | `gw test`; collects `build/jacoco/jacoco.xml` | `jacoco` plugin with the XML report on |
| Run Check Style | MR | `gw checkstyleMain checkstyleTest --continue` | `checkstyle` plugin and a config |
| SonarQube dev | MR | `gw sonarqube` | `org.sonarqube` plugin **5.0+** (see below) |
| Coverage | prod default branch | `gw jacocoTestCoverageVerification` | `jacoco` plugin |
| Publish | prod default branch, **manual** | `gw manualPublish -PrequiresI18n` | a `manualPublish` task (see below) |

(Read from the `stable` templates, commit `2333939`, in 2026-12. Read the templates again if a job name is
unfamiliar.)

- **Jobs marked MR run only in merge-request pipelines** (`rules: if: $CI_MERGE_REQUEST_IID`).
  Pushing a branch shows a green or empty pipeline, and a missing task first shows up after the MR is
  open. Run `scripts/plugin-ci-check.sh` (Step 0) before opening the MR; it runs these commands on
  JDK 17.
- **Older repos may predate jobs that were added later.** For example, `ps-plugin-LogReader` had
  Spotless but no Checkstyle on any branch. Add the missing plug-in instead of turning the job off:
  `references/build.gradle` has a Checkstyle and JaCoCo setup that reports warnings without failing
  on the existing code. Say in the MR that the build setup changed, because the plug-in team owns
  it.
- **The CI image must match the Java target.** `voltron:stable` is Java 8 and `voltron17:stable` is
  Java 17. Moving a plug-in to the Java 17 SDK means changing `image:` in `.gitlab-ci.yml` too.
- **The SonarQube jobs ignore that `image:`.** The shared `.sonarqube` template sets its own
  `sonarsource/sonar-scanner-cli:4.6`, which is **Java 11**, so a repo on Spotless 8 fails there
  even though every other job passes. So does any repo whose `gradle/gradle-daemon-jvm.properties`
  asks for Java 17 (Gradle 8.8+ daemon JVM criteria). Until the template is updated, override it at the end of the
  repo's `.gitlab-ci.yml` (a local definition overrides the included one; `extends` resolves after
  the merge):

  ```yaml
  .sonarqube:
    image: registry.gitlab.appian-stratus.com/appian/prod/connected-system-plugins-infrastructure/voltron17:stable
    before_script:
      - source /scripts/pipeline_functions.sh
  ```
- **The SonarQube server rejects scanners on Java 17 or older** (`Java 17 is not supported. Please
  upgrade to Java 21 or newer, or use JRE auto-provisioning`). `org.sonarqube` 3.x cannot
  auto-provision; 5.0+ downloads the JRE the server asks for. `7.6.0.18749` works on Gradle 7.3.3.
  From 5.0 the task no longer has to compile first, and CI calls `gw sonarqube` alone, so add
  `tasks.named('sonarqube') { dependsOn 'classes', 'testClasses' }`. Keep the task name
  `sonarqube` — it is deprecated in favour of `sonar` but still registered, and the template calls it.
- **Publish is a manual job and calls `manualPublish`, not `publish`.** It runs only on the prod
  default branch or a `*-maint` branch, and only when someone starts it, so a missing task never
  turns a pipeline red. `pipeline_functions.sh` writes the Artifactory credentials into
  `$GRADLE_USER_HOME/gradle.properties` as `appianArtifactsUsername` and `appianArtifactsApiKey`.
  The templates do not name the Artifactory repository URL. Get it from the plug-in team or a repo
  that already publishes; do not guess it. (The `.artifactory` template, which runs
  `gw publish -PrequiresI18n`, exists but no job extends it.)
- **Some failures belong to the CI platform, not the repo.** Stop changing the repo and raise them
  with the CI team when you see: `Not authorized. Please check the user token in the property
  'sonar.token'` (the shared scanner credentials, written by `pipeline_functions.sh`), or
  `AccessDeniedException ... ssm:GetParameter` while sourcing `pipeline_functions.sh` (the
  project's AWS role). The second is printed while the script is sourced, so it can show up in any
  job; on its own it did not fail the SonarQube job, which does not download from Artifactory.
- **Base the work branch on the MR's target branch.** Maintenance lines such as `v3.0.0` may exist
  only in prod. A branch someone else created in dev can start from dev `master` instead. Check
  `git merge-base --is-ancestor origin/<target> <branch>` before pushing. If the branch has the
  wrong base and no commits of its own, reset it onto `origin/<target>`, cherry-pick your work, and
  push with `--force-with-lease=<branch>:<old-sha>` so nobody's commits can be overwritten.

## Step 6: Retro at the end of every plug-in build

When a plug-in build finishes — and again after code review feedback comes back — run a short retro
with the user before closing out:

1. List what went wrong: build failures, deploy errors, wrong assumptions, review comments.
2. For each one, ask: would this skill have prevented it if it had said so?
3. If yes, add the lesson here — a row in **Common mistakes** or a note in the relevant
   `references/` file — written as a general rule with a concrete example, not as a story about
   this plug-in.
4. Commit the skill change so the next build starts with the lesson.

Skip lessons that are specific to one plug-in's business logic; keep the ones that would apply to
the next plug-in too.
