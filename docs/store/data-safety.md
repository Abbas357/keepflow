# The data safety form

For Play Console, Policy and programs, App content. The answers follow the privacy policy
(`lib/core/legal/privacy_policy.dart`): when one changes, change the other.

They are for a build that has a Supabase address, with sign-in and sync. A build without one
sends nothing at all.

## Data collection and security

| Question | Answer |
| --- | --- |
| Does the app collect or share any of the required user data types? | Yes |
| Is all of it encrypted in transit? | Yes (HTTPS) |
| How can people create an account? | OAuth (Sign in with Google) |
| Address for deleting an account | https://abbas357.github.io/keepflow/delete-account/ |
| Can people ask for some data to be deleted without deleting the account? | Yes: they delete notes and files in the app |

## Data types

**Shared** is No for every type. Supabase, Google and GitHub handle data for KeepFlow, and a
person shares a category by their own action; Play counts neither as sharing.

**Processed ephemerally** is No for every type below.

| Play's type | What it is here | Required or optional | Purposes |
| --- | --- | --- | --- |
| Location, Approximate location | The country only, from the SIM, network, time zone or language. No GPS, no permission | Required | Analytics |
| Personal info, Name | From Google, or typed in the profile and seen by those you share with | Optional | App functionality, Account management |
| Personal info, Email address | From Google, and the address of a person you invite | Optional | App functionality, Account management |
| Personal info, User IDs | The Google account ID and the account's own id | Optional | App functionality, Account management |
| Photos and videos, Photos | Pictures in notes, and the Google profile photo | Optional | App functionality |
| Photos and videos, Videos | Videos in notes | Optional | App functionality |
| Files and docs, Files and docs | Files in notes | Optional | App functionality |
| App activity, Other user-generated content | Categories, notes, their earlier versions, reminders | Optional | App functionality |
| App activity, Other actions | In a shared category, who changed which note and when | Optional | App functionality |
| Device or other IDs | A random id for each installation; after sign-in, Firebase's notification token | Required | Analytics, App functionality |

Why the first and the last are "Required": the country, the device type and the random id are
sent when the app first runs, before anyone could switch it off. Settings, Usage statistics
stops it and deletes what was sent.

Not collected: precise location, phone number, contacts, messages, payment details, health
data, audio, calendar, web history, crash logs. The last ten searches, the PIN's hash and
which notes were opened stay on the device.

## The other forms under App content

| Form | Answer |
| --- | --- |
| Ads | No ads |
| App access | Some parts are restricted: sync and sharing need Sign in with Google. Everything else works without it. Say that any Google account can be used |
| Content rating | Utility or productivity. The notes people share are seen only by those they invite: answer Yes to people sharing content with each other, and No to every question about violence, sex, drugs and gambling |
| Target audience | 13 and over (the policy says it is not for children under 13) |
| News app, Health, Financial features, Government app | No |
| Advertising ID | No |
