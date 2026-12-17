<!--
Licensed to the Apache Software Foundation (ASF) under one or more
contributor license agreements.  See the NOTICE file distributed with
this work for additional information regarding copyright ownership.
The ASF licenses this file to You under the Apache License, Version 2.0
(the "License"); you may not use this file except in compliance with
the License.  You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
-->

# Releasing Apache OpenNLP Models

Releases are staged, voted on and published through [Apache Trusted Releases (ATR)](https://releases.apache.org) with the `atr` client.
The ATR project key is `opennlp-models`. ATR does not build or sign anything and does not publish to Maven Central: the model jars go
through the Nexus staging repository as before.

The [OpenNLP release guide](https://opennlp.apache.org/release.html) describes the general steps (KEYS file, credentials, website, merging,
failed votes). This page only covers what is specific to the models. `x.y.z` is the release version.

## One-time setup

Install the client and sign in, with a token from https://releases.apache.org/tokens:

```bash
uv tool install "apache-trusted-releases @ git+https://github.com/apache/tooling-releases-client"
atr set asf.uid <your-asf-uid>
atr set tokens.pat
atr jwt refresh
```

`atr rsync` also needs an SSH public key, registered at https://releases.apache.org/keys.

A PMC member sets these project settings once on the website:

| Setting | Value |
|---|---|
| Repositories | `https://github.com/apache/opennlp-models.git`; without it, ATR does not compare the source archive with the tag |
| Start vote template URL | `https://raw.githubusercontent.com/apache/opennlp-models/main/dev-tools/atr/start-vote-template.txt` |
| Announce release template URL | `https://raw.githubusercontent.com/apache/opennlp-models/main/dev-tools/atr/announce-template.txt` |

The download path suffix can stay empty: the default is `opennlp-models-x.y.z`, the directory used by earlier releases.

## Build and stage

```bash
umask 022
mvn release:prepare     # tag: opennlp-models-x.y.z
mvn release:perform
```

Close the staging repository at https://repository.apache.org. Note the output of `java -version` for the vote email.

## Upload to ATR

The release candidate consists of the source archive, its signature and its checksum:

```bash
mkdir candidate
cp target/checkout/target/opennlp-models-x.y.z-source-release.zip{,.asc,.sha512} candidate/

atr release start opennlp-models x.y.z
atr rsync opennlp-models x.y.z ./candidate/
atr release commit opennlp-models x.y.z "$(git rev-parse 'opennlp-models-x.y.z^{commit}')"

atr check wait opennlp-models x.y.z --timeout 300
atr check status opennlp-models x.y.z --verbose
atr check blockers opennlp-models x.y.z --members
atr check concerns opennlp-models x.y.z --members
```

No blockers or concerns are expected. ATR runs Apache RAT with the exclusions from `.rat-excludes`, as `mvn verify` does.

## Vote

Fill in `dev-tools/atr/start-vote-template.txt` and save it as `vote.txt`. A body passed with `--body-file` is sent unchanged, so replace
the `{{...}}` placeholders as well as the values in `[...]`. The website replaces the `{{...}}` placeholders itself. The release guide lists
their values.

```bash
atr revisions opennlp-models x.y.z     # the latest revision is the one to vote on
atr vote start opennlp-models x.y.z --revision <revision> -m dev@opennlp.apache.org -d 72 \
  --subject "[VOTE] Release Apache OpenNLP Models x.y.z" --body-file vote.txt
atr vote tabulate opennlp-models x.y.z
```

An email vote can only be resolved on the website (Vote page, *Resolve vote*).

## Publish and announce

1. Release the Nexus staging repository.
2. Publish the files on the website (Finish page, *Publish to ASF Distribution Area*) to `dist/release/opennlp/opennlp-models-x.y.z/`.
3. Fill in `dev-tools/atr/announce-template.txt` in the same way as the vote email, and send it:

```bash
atr announce opennlp-models x.y.z -m announce@apache.org --cc dev@opennlp.apache.org --cc users@opennlp.apache.org --body-file announce.txt
```

## Reproducible builds

All timestamps come from `project.build.outputTimestamp`, which `mvn release:prepare` sets. To verify a release candidate, rebuild the tag and
compare it with the staging repository:

```bash
git clone --branch opennlp-models-x.y.z https://github.com/apache/opennlp-models.git opennlp-models-rebuild
cd opennlp-models-rebuild
umask 022
mvn clean verify artifact:compare -Papache-release -Dgpg.skip \
  -Dreference.repo=https://repository.apache.org/content/repositories/orgapacheopennlp-<number>
sha512sum target/opennlp-models-x.y.z-source-release.zip
```

- The source archive does not depend on the machine, the umask or the JDK.
- The jars contain the file permissions of the checkout, so they need the umask 022, which is the default on most systems.
- The model jars do not depend on the JDK. The class file and the Javadoc of `opennlp-models-test` do, so use the JDK named in the vote email.
- The build downloads the models from `https://dist.apache.org/repos/dist/release/opennlp/models/` and verifies their SHA-256. A tag can only be
  rebuilt as long as its models are available there.
