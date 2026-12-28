# Release Ninja Greyhound

A release builds the Android app and uploads it to the **internal testing**
track of Google Play. You promote it to other tracks in Play Console.

- [Release](#release): every time.
- [First-time setup](#first-time-setup): once.
- [Before closed testing](#before-closed-testing)
- [Troubleshooting](#troubleshooting)
- [Add a platform](#add-a-platform)

The workflows are
[`ninja_release.yaml`](../../.github/workflows/ninja_release.yaml) and
[`ninja_release_android.yaml`](../../.github/workflows/ninja_release_android.yaml).

## Release

1. Set the new `version` in [`client/pubspec.yaml`](client/pubspec.yaml), for
   example `0.2.0`. Do not add a build number.
2. In [`client/CHANGELOG.md`](client/CHANGELOG.md), write the section of this
   version and its date. The app shows this file to its users.

   ```md
   ## 0.2.0

   **Date:** YYYY-MM-DD
   ```

3. Merge to `main`.
4. On GitHub, open **Actions** > **Release Ninja Greyhound** >
   **Run workflow**. Choose the branch `main`, keep **Android** selected and
   start it.

The workflow runs the checks, builds the app bundle, checks its signature and
uploads it. It starts only from `main`.

### Build numbers

- CI computes the build number: the run number of the workflow plus 100. All
  the platforms of one run get the same number.
- A failed run also takes a number. Gaps are fine.
- Numbers under 100 are for bundles that you upload by hand.
- If you rename `ninja_release.yaml`, the run number restarts from 1. Raise the
  `100` in that file above the last published build number.

If a run failed after the upload, start a **new** run. Do not use **Re-run**:
it keeps the same build number, and Google Play refuses it.

## First-time setup

You need:

- A Google Play developer account.
- A Google Cloud account.
- The [GitHub CLI](https://cli.github.com/), signed in as an admin of the
  repository (`gh auth login`).
- The [Google Cloud CLI](https://cloud.google.com/sdk/docs/install). On macOS:
  `brew install --cask gcloud-cli`. Then `gcloud auth login`.

Run steps 1, 3 and 5 in the same terminal: they share some shell variables.

### 1. Create the upload key

The upload key signs the bundles that you send to Google Play.

`keytool` comes with Java. If your Mac has no Java, use the one inside Android
Studio. Change the path if Android Studio is in another folder:
`fvm flutter doctor -v` shows where its Java is.

```sh
KEYTOOL="/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool"
KEYSTORE="$HOME/keys/ninja_greyhound/upload-keystore.jks"
mkdir -p "$(dirname "$KEYSTORE")"
"$KEYTOOL" -genkeypair -keystore "$KEYSTORE" -alias upload -keyalg RSA -keysize 2048 -validity 10000
```

`keytool` asks for a password and some details about you. The details are
visible in the certificate.

- Use a long password with **letters and digits only**. The same password
  protects the keystore and the key.
- Keep a safe copy of the keystore and of the password, outside the repository.
  Never commit them.

### 2. Create the app in Play Console

1. In [Play Console](https://play.google.com/console), create the app.
2. Open **Test and release** > **Testing** > **Internal testing**. In the
   **Testers** tab, create an email list and select it.

> [!WARNING]
> The first upload sets the `applicationId` of the app,
> `it.mattiapispisa.ninjagreyhound`. After that you **cannot change it**.

The first bundle must be uploaded by hand: the Google Play API cannot create an
app.

Set up the workspace, from the repository root:

```sh
fvm dart pub get
fvm dart run melos bootstrap
```

Create `apps/ninja_greyhound/client/android/key.properties`. Git ignores it.
`storeFile` is the absolute path of the keystore: `~` and `$HOME` do not work
here.

```properties
storeFile=/absolute/path/to/upload-keystore.jks
storePassword=<password>
keyAlias=upload
keyPassword=<password>
```

Build the bundle with build number 1:

```sh
cd apps/ninja_greyhound/client
fvm flutter build appbundle --release --build-number=1 --dart-define-from-file=production.json
```

[`production.json`](client/production.json) holds the address of the public
signaling server.

Check the signature **before you upload**. Without `key.properties`, the build
signs with the debug key and does not fail.

```sh
"$KEYTOOL" -J-Duser.language=en -printcert -jarfile build/app/outputs/bundle/release/app-release.aab
```

The output must show a certificate with your details. It must not show
`CN=Android Debug` or `Not a signed jar file`.

Then, in **Internal testing**, create a release, upload
`build/app/outputs/bundle/release/app-release.aab` and roll it out. Keep
[Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756)
on: Google holds the key that signs the app, and you can replace a lost upload
key.

The testers join with the link in the **Testers** tab.

Go back to the repository root:

```sh
cd ../../..
```

### 3. Set up Google Cloud

CI signs in to Google with Workload Identity Federation. There is no JSON key.
Only the `google-play` environment of this repository can use the service
account.

Choose a project id. It must be unique in all of Google Cloud.

```sh
PROJECT_ID="<your-project-id>"
gcloud projects create "$PROJECT_ID"
```

Skip the second command if you already have a project. Then enable the APIs and
create a service account. Give it **no roles**.

```sh
gcloud services enable androidpublisher.googleapis.com iamcredentials.googleapis.com sts.googleapis.com --project="$PROJECT_ID"

gcloud iam service-accounts create ninja-greyhound-release --project="$PROJECT_ID"

SERVICE_ACCOUNT="ninja-greyhound-release@$PROJECT_ID.iam.gserviceaccount.com"
```

Create the pool and the OIDC provider:

```sh
gcloud iam workload-identity-pools create github --project="$PROJECT_ID" --location=global

gcloud iam workload-identity-pools providers create-oidc ninja-greyhound \
  --project="$PROJECT_ID" \
  --location=global \
  --workload-identity-pool=github \
  --issuer-uri="https://token.actions.githubusercontent.com" \
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.environment=assertion.environment" \
  --attribute-condition="assertion.repository == 'MattiaPispisa/crdt' && assertion.environment == 'google-play'"
```

Let the repository use the service account:

```sh
POOL="$(gcloud iam workload-identity-pools describe github --project="$PROJECT_ID" --location=global --format='value(name)')"

gcloud iam service-accounts add-iam-policy-binding "$SERVICE_ACCOUNT" \
  --project="$PROJECT_ID" \
  --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/$POOL/attribute.repository/MattiaPispisa/crdt"
```

Keep these two values for step 5:

```sh
PROVIDER="$(gcloud iam workload-identity-pools providers describe ninja-greyhound --project="$PROJECT_ID" --location=global --workload-identity-pool=github --format='value(name)')"
echo "$PROVIDER"
echo "$SERVICE_ACCOUNT"
```

### 4. Invite the service account in Play Console

1. Open **Users and permissions** > **Invite new users**.
2. Enter the email address of the service account.
3. In **App permissions**, add **only this app** and select:
   - **View app information (read-only)**
   - **Release apps to testing tracks**
4. Give no account permissions. Send the invite.

### 5. Set up the GitHub environment

Create the environment `google-play` and allow only the branch `main`:

```sh
gh api --method PUT repos/MattiaPispisa/crdt/environments/google-play \
  -F "deployment_branch_policy[protected_branches]=false" \
  -F "deployment_branch_policy[custom_branch_policies]=true"

gh api --method POST repos/MattiaPispisa/crdt/environments/google-play/deployment-branch-policies \
  -f name=main \
  -f type=branch
```

If you add required reviewers to this environment, each release asks for
approval twice: the build job and the publish job both use it.

Set the two secrets. The first command reads the keystore from the file. The
second one asks you for the password, so it does not stay in the shell history.

```sh
base64 -i "$KEYSTORE" | gh secret set ANDROID_KEYSTORE_BASE64 --env google-play --repo MattiaPispisa/crdt

gh secret set ANDROID_KEYSTORE_PASSWORD --env google-play --repo MattiaPispisa/crdt
```

Set the variables:

```sh
gh variable set ANDROID_KEY_ALIAS --env google-play --repo MattiaPispisa/crdt --body upload
gh variable set GCP_WORKLOAD_IDENTITY_PROVIDER --env google-play --repo MattiaPispisa/crdt --body "$PROVIDER"
gh variable set GCP_SERVICE_ACCOUNT --env google-play --repo MattiaPispisa/crdt --body "$SERVICE_ACCOUNT"
```

| Name | Kind | Value |
| --- | --- | --- |
| `ANDROID_KEYSTORE_BASE64` | secret | The keystore, in base64 |
| `ANDROID_KEYSTORE_PASSWORD` | secret | The password of the keystore and of the key |
| `ANDROID_KEY_ALIAS` | variable | `upload` |
| `GCP_WORKLOAD_IDENTITY_PROVIDER` | variable | `projects/<number>/locations/global/workloadIdentityPools/github/providers/ninja-greyhound` |
| `GCP_SERVICE_ACCOUNT` | variable | `ninja-greyhound-release@<project id>.iam.gserviceaccount.com` |
| `PLAY_RELEASE_STATUS` | variable, optional | `completed` (default) or `draft`. See [Troubleshooting](#troubleshooting) |

## Before closed testing

Internal testing does not need these. Do them before closed testing:

- Publish a privacy policy.
- Complete the app setup in Play Console: the privacy policy address, the
  declarations and the store listing. The **Dashboard** lists the tasks.
- If your developer account is personal and was created after 13 November 2023,
  you need a closed test with **at least 12 testers for 14 days in a row**
  before you can ask for production.
  See [the rules](https://support.google.com/googleplay/android-developer/answer/14151465).

## Troubleshooting

**`Only releases with status draft may be created on draft app`**

The app is still a draft in Play Console. Upload draft releases:

```sh
gh variable set PLAY_RELEASE_STATUS --env google-play --repo MattiaPispisa/crdt --body draft
```

Start a new run. Then confirm the release by hand in Play Console. When the app
is no longer a draft, delete the variable:

```sh
gh variable delete PLAY_RELEASE_STATUS --env google-play --repo MattiaPispisa/crdt
```

**`Package not found`**

One of these is missing:

- The first bundle, uploaded by hand ([step 2](#2-create-the-app-in-play-console)).
- The permission of the service account on this app
  ([step 4](#4-invite-the-service-account-in-play-console)).

**The build number (version code) was already used**

Start a new run, not a **Re-run**. If the number is still too low, raise the
`100` in `ninja_release.yaml`. See [Build numbers](#build-numbers).

**`Missing in the google-play environment`**

Set the names in the message ([step 5](#5-set-up-the-github-environment)).

## Add a platform

Each platform has its own workflow file, runner, secrets and tools.

1. Create `.github/workflows/ninja_release_<platform>.yaml`, called with
   `workflow_call`. Give it a `build_number` input, and use
   `--dart-define-from-file=production.json` to build. Copy the structure of
   the Android one.
2. Give it its own GitHub environment for secrets and variables, limited to
   `main`. Make it fail when one of them is missing.
3. In `ninja_release.yaml`, add a boolean input with the name of the platform.
4. In the same file, add a job like `android`: it `needs` `prepare` and
   `checks`, runs only `if` the input is selected, passes `build_number` and
   `secrets: inherit`, and asks only for the permissions it needs.
5. Add its setup and its errors to this guide.
