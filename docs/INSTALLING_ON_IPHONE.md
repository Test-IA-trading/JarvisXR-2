# Installing on iPhone

JARVIS XR is distributed as an unsigned IPA for personal sideload testing. The IPA must be signed during installation.

## Before You Begin

- Use a phone and Apple ID you are authorized to use.
- Back up important device data.
- Never share Apple ID passwords, verification codes, signing certificates, or provisioning profiles.
- Download sideloading tools only from their official sources.
- Read [Privacy](../PRIVACY.md), [Terms](../TERMS.md), and [Disclaimer](../DISCLAIMER.md).

## Download

1. Open the repository [Releases](https://github.com/Test-IA-trading/JarvisXR-2/releases).
2. Select the newest prerelease.
3. Download the unsigned IPA attached to that release. [Download the tested v12 IPA](https://github.com/Test-IA-trading/JarvisXR-2/releases/download/v2.0.0-preversion.12/JarvisXR-v12-cerveau-5f1c781-NON-SIGNEE.ipa).
4. Confirm the release and asset belong to `Test-IA-trading/JarvisXR-2`.

## Windows With AltServer or Sideloadly

1. Install the chosen sideloading tool and its required Apple device drivers.
2. Connect and unlock the iPhone by USB.
3. Tap **Trust This Computer** if prompted.
4. Select the IPA downloaded from the release.
5. Complete signing with an Apple ID intended for sideload testing.
6. Start the installation.
7. On iPhone, approve the developer profile if iOS requests it.
8. Enable Developer Mode if iOS requires it, then restart as directed.
9. Launch JARVIS and complete the first-run checks.

Free Apple ID signing commonly expires after seven days and requires refresh. Apple and sideloading tool policies can change.

## macOS With Xcode

1. Generate the Xcode project as described in [Building](BUILDING.md).
2. Open `JarvisXR.xcodeproj`.
3. Select your development team and connected device.
4. Allow Xcode to manage signing.
5. Build and run the `JarvisXR` scheme.

## Guided Access

Only enable Guided Access after confirming camera, microphone, speech, typed commands, Settings, and the exit process work correctly. Guided Access restricts app switching; it does not grant JARVIS additional system privileges.

## Installer la voix de référence hors ligne

Le dossier privé de la voix est livré séparément de l’IPA. Transférez **Jarvis-voix-iPhone.zip** sur votre iPhone par USB ou votre espace de fichiers habituel. Dans **Fichiers**, touchez le ZIP pour le décompresser, puis déplacez **Voix de reference** sous **Sur mon iPhone › JARVIS**. Prévoyez la place pour l’archive et le dossier décompressé. Le ZIP peut ensuite être retiré du téléphone.

Revenez dans **Réglages › Voix de Jarvis**. Touchez **Voix de référence hors ligne** pour écouter un essai. Pour vérifier l’autonomie, mettez le téléphone en mode avion, puis demandez une phrase nouvelle. La synthèse repose sur le modèle Core ML et le profil installés sur le téléphone. [Modèle public](https://huggingface.co/tinytrashlabs/Qwen3-TTS-0.6B-Base-ANE)
