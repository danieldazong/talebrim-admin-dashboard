// Drafts of talebrim.com's public pages for the micro-drama app (D15), read by
// admins at /drafts/{page} and published by D34 with the owner's yes. Until
// then the live pages (`data/public-pages.ts`) describe the app viewers have
// today, and stay as they are.
//
// Every statement describes what the app does at launch, from the
// architecture, the design, the code or the owner. No number the owner sets in
// Money or App settings appears (the wait, the expiry, the ladder, coin
// amounts, the comment limits, prices): a page that printed one would become
// untrue the day it changed. D34 checks every "where to tap" against the
// built app before publishing.

import {
  OPERATOR,
  OPERATOR_FULL,
  email,
  list,
  p,
  steps,
  type PublicDocument,
} from "@/data/public-pages";

/** The date of the draft; D34 sets the date of publication. */
const DRAFTED = "3 December 2026";

const GUIDELINES_LINK = { text: "Community guidelines", href: "/community-guidelines" };

export const HELP_DRAFT: PublicDocument = {
  path: "/help",
  title: "Help",
  navLabel: "Help",
  description: "Watching, coins, rewards, Talebrim Unlimited, comments and your account in Talebrim.",
  updated: DRAFTED,
  intro: [p("Answers to common questions about the Talebrim app. Can't find yours? Email ", email(), ".")],
  sections: [
    {
      id: "getting-started",
      heading: "Getting started",
      blocks: [
        p(
          "The first time you open Talebrim, it asks whether you're 18 or older. Then the episodes start playing: you can watch the free episodes straight away, without an account.",
        ),
        p(
          "Talebrim asks you to sign in when you do something that needs an account, like saving a series, liking an episode, commenting or using coins. Continue with Apple, with Google, or with your email address (we send you a code).",
        ),
      ],
    },
    {
      id: "watching",
      heading: "Watching",
      blocks: [
        p(
          "Watch plays one series after another: swipe up for the next. Open a series from Discover or My List to watch it in order: swipe up or down to move between its episodes, and tap Episodes to jump to any of them.",
        ),
        p(
          "When an episode ends, the next one starts by itself after a short countdown. Tap Stay here to stay where you are, or turn off autoplay in Profile → Playback.",
        ),
        p(
          "Your place in each episode is saved to your account, so Continue watching picks up where you left off, on any phone you sign in on.",
        ),
        p(
          "Captions are on from the start. Turn them off with the captions button in the player, or change them in Profile → Captions. To use less mobile data, turn on the data saver in Profile → Playback.",
        ),
      ],
    },
    {
      id: "my-list-and-alerts",
      heading: "My List and new episodes",
      blocks: [
        p(
          "Tap My List beside an episode to save its series. The My List tab keeps the series you saved, and History every series you've watched.",
        ),
        p(
          "To get an alert when a series on your My List has a new episode, turn on Profile → Notifications. The bell on Discover shows what's new.",
        ),
      ],
    },
    {
      id: "coins",
      heading: "Coins",
      blocks: [
        p("The first episodes of every series are free. Coins unlock the locked ones."),
        list(
          [
            "Buy coins in Get coins, from Profile → Coins or from a locked episode. Each pack shows its price in your currency before you buy.",
          ],
          [
            "Bought coins never expire. Earned coins, from the daily reward and tasks, expire on the date shown in Wallet, and they're spent first.",
          ],
          [
            "Unlock the rest, on a locked episode, unlocks the series' locked episodes that are out now, for fewer coins than one at a time. Episodes released later unlock one at a time.",
          ],
          [
            "Turn on Unlock next episodes automatically, on a locked episode or in Wallet, and the next locked episode unlocks with coins when the countdown ends. Each time, the app shows what it cost.",
          ],
          ["Wallet shows your balance, when your earned coins expire, and the history of your coins."],
        ),
      ],
    },
    {
      id: "free-after-a-wait",
      heading: "Free after a wait",
      blocks: [
        p(
          "You can also watch locked episodes free, one at a time: one episode of each series opens free after a wait, and the next wait starts when you use it. A locked episode shows how long is left; when the wait is over, tap Watch free now. Members of Talebrim Unlimited don't need it.",
        ),
      ],
    },
    {
      id: "rewards",
      heading: "The daily reward and tasks",
      blocks: [
        p(
          "Open Rewards from Profile → Daily reward, or from your streak on Watch, and claim earned coins once a day, through a seven-day streak that then starts again. Your day starts at your own midnight.",
        ),
        p(
          "If you miss a day, the streak saver can keep your streak going. Tasks, like adding series to My List or finishing episodes, pay earned coins once they're done. For a reminder, turn on Remind me in the evening in Rewards.",
        ),
      ],
    },
    {
      id: "talebrim-unlimited",
      heading: "Talebrim Unlimited",
      blocks: [
        p(
          "Talebrim Unlimited opens every episode of every series, for as long as you're a member. Subscribe from See plans in Profile, or from a locked episode.",
        ),
        p(
          "Already a member, on a new phone? Use Restore purchases on the Talebrim Unlimited screen. To change or cancel your plan, use Manage subscription there, or Google Play or the App Store.",
        ),
      ],
    },
    {
      id: "comments",
      heading: "Comments",
      blocks: [
        p(
          "Tap Comments beside an episode to read what other viewers think, and to add yours. Other viewers see your comment name, which starts as your first name and last initial. Change it in Profile → Comment name.",
        ),
        p(
          "Tap More on a comment to report it (Report comment), to stop seeing that account's comments (Block), or, on your own, to delete it (Delete comment). Profile → Blocked accounts undoes a block.",
        ),
        p("What's welcome, and what isn't, is in our ", GUIDELINES_LINK, "."),
      ],
    },
    {
      id: "your-account",
      heading: "Your account",
      blocks: [
        p("Sign out in Profile. Your coins and progress stay with your account."),
        p(
          "Deleting your account, in Profile → Delete account, removes it and everything saved to it, including any coins you haven't spent. See ",
          { text: "Delete your Talebrim account", href: "/delete-account" },
          ".",
        ),
        p("To stop sharing usage analytics, turn off Profile → Usage analytics."),
      ],
    },
    {
      id: "contact",
      heading: "Contact us",
      blocks: [
        p(
          "Still stuck? In the app, go to Profile → Help and send us a message: it tells us your app's version and your phone's model for you, and we reply to your account's email. Or email ",
          email(),
          " and tell us your phone's model and what happened.",
        ),
      ],
    },
  ],
};

export const COMMUNITY_GUIDELINES_DRAFT: PublicDocument = {
  path: "/community-guidelines",
  title: "Community guidelines",
  navLabel: "Community guidelines",
  description: "What comments on Talebrim are for, what isn't allowed, and how to report a comment or block an account.",
  updated: DRAFTED,
  intro: [
    p(
      "Every episode on Talebrim has its own comments, where viewers talk about what they've just watched. These guidelines keep them kind and free of spoilers. They're part of our ",
      { text: "Terms of Use", href: "/terms" },
      ".",
    ),
  ],
  sections: [
    {
      id: "what-comments-are-for",
      heading: "What comments are for",
      blocks: [
        p(
          "Talking about the episode with other viewers. Because each episode has its own comments, nothing said under episode 7 can spoil episode 30.",
        ),
        p("Anyone who can open an episode can read its comments. Posting, liking, reporting and blocking need an account."),
      ],
    },
    {
      id: "what-isnt-allowed",
      heading: "What isn't allowed",
      blocks: [
        list(
          [
            "Harassment or hate: insults, threats or attacks on anyone, including for their race, ethnicity, religion, gender, sexuality or disability.",
          ],
          ["Sexual content: explicit sexual comments, or sexual remarks aimed at other viewers."],
          ["Spam: ads, scams, offers of coins or money, or the same message again and again."],
          ["Spoilers: what happens in later episodes. Keep each comment about the episode it's under."],
          ["Links: comments are plain text, so a comment with a link isn't posted."],
        ),
      ],
    },
    {
      id: "what-happens",
      heading: "What happens to a comment that breaks them",
      blocks: [
        list(
          [
            "Talebrim checks every comment before it's posted, and one that breaks these guidelines can't be posted. An account can also post only so many comments a minute and a day.",
          ],
          ["A comment reported by several viewers is hidden from everyone until we've reviewed it."],
          [
            "We review every report within 24 hours. A comment that breaks these guidelines is removed, and its author can be stopped from commenting for a time. If we remove a comment by mistake, we restore it.",
          ],
          [
            "Serious or repeated breaches can close the account, under our ",
            { text: "Terms of Use", href: "/terms" },
            ".",
          ],
        ),
      ],
    },
    {
      id: "reporting",
      heading: "Reporting a comment",
      blocks: [
        steps(
          ["Tap More on the comment."],
          [
            "Tap Report comment, and choose a reason: Spam, Harassment or hate, Sexual content, Spoiler, or Something else.",
          ],
        ),
        p("The comment disappears for you at once, and we review every report within 24 hours."),
      ],
    },
    {
      id: "blocking",
      heading: "Blocking an account",
      blocks: [
        steps(["Tap More on one of their comments."], ["Tap Block followed by their name, then confirm."]),
        p("You won't see their comments any more. To undo it, open Profile → Blocked accounts and tap Unblock."),
      ],
    },
    {
      id: "your-comment-name",
      heading: "The name other viewers see",
      blocks: [
        p(
          "Other viewers see your comment name and your initials, never your email address or photo. It starts as your first name and last initial, and you can change it in Profile → Comment name. A name that pretends to be Talebrim or its staff, or that has an @ in it, isn't accepted.",
        ),
      ],
    },
    {
      id: "deleting-your-comments",
      heading: "Deleting your own comments",
      blocks: [
        p(
          "Tap More on your comment, then Delete comment. It's deleted with any replies under it. You can delete a comment while other viewers can see it. One that was hidden or removed stays, seen only by our team, until you delete your account: it's the record of our decision.",
        ),
      ],
    },
    {
      id: "contact",
      heading: "Contact",
      blocks: [p("Questions about these guidelines, or about a decision we made: email ", email(), ".")],
    },
  ],
};

export const TERMS_OF_USE_DRAFT: PublicDocument = {
  path: "/terms",
  title: "Terms of Use",
  navLabel: "Terms",
  description: "The terms for using the Talebrim app and talebrim.com.",
  updated: DRAFTED,
  intro: [
    p(
      `These terms are an agreement between you and ${OPERATOR_FULL} ("we", "us"), which provides Talebrim. They apply when you use the Talebrim app or talebrim.com. By creating an account or using the app, you agree to them. Please read them with our `,
      { text: "Privacy Policy", href: "/privacy" },
      " and our ",
      GUIDELINES_LINK,
      ".",
    ),
  ],
  sections: [
    {
      id: "who-can-use-talebrim",
      heading: "Who can use Talebrim",
      blocks: [
        p("You must be at least 18 years old. Talebrim's series are made for adults, and every one is labelled Mature 18+."),
        p(
          "You can watch the free episodes without an account. You need one to save series to My List, like episodes, comment, use coins and rewards, and subscribe to Talebrim Unlimited. Keep your sign-in secure, and tell us if you think someone else is using your account.",
        ),
      ],
    },
    {
      id: "what-talebrim-offers",
      heading: "What Talebrim offers",
      blocks: [
        p(
          "Talebrim offers drama series told in short episodes. The first episodes of each series are free. The rest open with coins, with Talebrim Unlimited, or one at a time, free, after a wait the app shows.",
        ),
        p(
          "We add series and episodes over time, and we may change, update or remove series and features. We may also ask you to update the app, and an older version may not play until you do.",
        ),
      ],
    },
    {
      id: "coins",
      heading: "Coins",
      blocks: [
        list(
          [
            "Coins unlock episodes in Talebrim. You can buy them in packs in the app, or earn them through the daily reward and tasks.",
          ],
          ["Coins have no cash value. They can't be exchanged, transferred or sold, and they work only in Talebrim."],
          [
            "Bought coins, including any bonus coins in a pack, never expire. Earned coins expire on the date the app shows, and they're spent first, the soonest to expire first.",
          ],
          [
            "Coins belong to your account, so they're there on any phone you sign in on, and they're lost when you delete your account.",
          ],
          [
            "Coin purchases are not refundable, except as the stores or the law require. If a store refunds a purchase, the coins left from it are taken back, and any you'd already spent become a debt that comes off your balance until coins you buy later repay it. Episodes you unlocked stay unlocked.",
          ],
          ["Unlocking the rest of a series unlocks the episodes out at that moment. Episodes released later unlock one at a time."],
          [
            "Auto-unlock is your choice, and it's off until you turn it on. When it's on, the next locked episode unlocks with coins when the countdown ends, and the app shows what each one cost.",
          ],
        ),
      ],
    },
    {
      id: "subscription",
      heading: "Talebrim Unlimited",
      blocks: [
        list(
          [
            "Talebrim Unlimited opens every episode of every series, for as long as you're a member. Its plans and prices, including any lower price for a first period, are shown in the app before you buy.",
          ],
          ["Payment is handled by Google Play or the App Store, and charged to your Google or Apple account."],
          [
            "A subscription renews automatically at the end of each period until you cancel it. You can cancel at any time in Google Play or the App Store, and you keep access until the end of the period you've paid for.",
          ],
          ["Payments are not refundable, except as the stores or the law require."],
          ["Deleting your Talebrim account doesn't cancel a subscription. Cancel it in Google Play or the App Store first."],
          ["After reinstalling the app or changing phones, use Restore purchases on the Talebrim Unlimited screen."],
        ),
      ],
    },
    {
      id: "comments",
      heading: "Comments",
      blocks: [
        p(
          "Comments are public: anyone who can open the episode can read them. What you post must follow our ",
          GUIDELINES_LINK,
          ". We may hide or remove a comment, and stop an account from commenting for a time, when it breaks them.",
        ),
      ],
    },
    {
      id: "using-the-series",
      heading: "Using the series",
      blocks: [
        p(
          `The series, including their video, captions, posters and artwork, belong to ${OPERATOR}. We give you a personal, non-transferable licence to watch them in the app, for your own non-commercial use.`,
        ),
        p("Don't copy, record, sell or publish them, or share copies of them, and don't try to get around locked episodes."),
      ],
    },
    {
      id: "acceptable-use",
      heading: "Acceptable use",
      blocks: [
        p(
          "Don't misuse Talebrim. That means no reverse engineering or tampering with the app, no automated access or scraping, no attempts to get into other people's accounts or our systems, and nothing unlawful.",
        ),
      ],
    },
    {
      id: "ending",
      heading: "Ending your use",
      blocks: [
        p(
          "You can stop using Talebrim at any time, and delete your account in Profile → Delete account. We may suspend or close an account that breaks these terms or our Community guidelines. We'll tell you why, unless the law or security stops us.",
        ),
      ],
    },
    {
      id: "disclaimers",
      heading: "Disclaimers",
      blocks: [
        p(
          "We work to keep Talebrim available and working well, but it is provided as it is and as available, without warranties beyond those the law requires.",
        ),
      ],
    },
    {
      id: "liability",
      heading: "Our liability",
      blocks: [
        p(
          "To the extent the law allows, we aren't liable for indirect or consequential losses, and our total liability to you is limited to the amount you paid for Talebrim in the 12 months before your claim. Nothing in these terms limits liability that the law doesn't allow us to limit.",
        ),
      ],
    },
    {
      id: "governing-law",
      heading: "Governing law",
      blocks: [
        p(
          "These terms are governed by the laws of the State of North Carolina, United States, without regard to its conflict-of-law rules. If you live outside the United States, you keep any protection that the consumer laws of your country give you and that can't be waived by agreement.",
        ),
      ],
    },
    {
      id: "changes",
      heading: "Changes to these terms",
      blocks: [
        p(
          "We may update these terms. When we do, we change the date at the top, and we email you before a significant change takes effect. If you keep using Talebrim after that, the updated terms apply.",
        ),
      ],
    },
    {
      id: "contact",
      heading: "Contact",
      blocks: [p(`${OPERATOR}, North Carolina, United States. Questions about these terms: `, email(), ".")],
    },
  ],
};

export const PRIVACY_POLICY_DRAFT: PublicDocument = {
  path: "/privacy",
  title: "Privacy Policy",
  navLabel: "Privacy",
  description: "What the Talebrim app collects, why, who processes it for us, and how to delete it.",
  updated: DRAFTED,
  intro: [
    p(
      "Talebrim is an app for watching drama series told in short episodes. This policy explains what we collect when you use the app or talebrim.com, why we collect it, who processes it for us, and the choices you have.",
    ),
    p("We don't sell your personal information, and we don't use it for advertising."),
  ],
  sections: [
    {
      id: "who-we-are",
      heading: "Who we are",
      blocks: [
        p(
          `Talebrim is provided by ${OPERATOR_FULL} ("we", "us"). We're responsible for the personal information this policy describes. You can reach us at `,
          email(),
          ".",
        ),
      ],
    },
    {
      id: "what-we-collect",
      heading: "What we collect",
      blocks: [
        list(
          [
            "Your answer to the age check. The first time you open the app, it asks whether you're 18 or older, and keeps your answer on your phone. We don't ask for your date of birth.",
          ],
          [
            "Account details. You can watch the free episodes without an account. When you create one, our sign-in provider, Clerk, stores your email address. If you sign in with Google, it also receives the name and profile photo on your Google account. If you sign in with Apple, it receives the email address Apple gives it, which can be a private address that forwards to yours, and your name if you choose to share it. The app shows your photo on your Profile, or your initials if your account has none.",
          ],
          [
            "Watching. So you can pick up where you left off on any phone, we store how far you've watched each episode and whether you finished it, the series on your My List, the episodes you like, and the tags you picked in Your tastes. Other viewers see only how many likes an episode has, never who liked it.",
          ],
          [
            "Comments. When you comment, we store your comments, the comment name you chose, the comments you like, the comments you report and the reason you gave, and the accounts you block. Anyone who can open an episode can read its comments, shown with your comment name and initials, never your email or photo. You can delete a comment of yours while it's visible, and its replies go with it. A comment that was hidden or removed stays, seen only by our team, until you delete your account, as the record of that decision.",
          ],
          [
            "Coins and rewards. We keep your bought and earned coins and the episodes you unlock, with a history of top-ups, unlocks, expiries, refunds and any correction our team makes to your coins, with its reason, which you can see in Wallet. For each coin purchase we keep the store's transaction ID. For the daily reward and tasks, we keep the days you claimed and the tasks you completed, and your phone's time zone, so your day starts at your own midnight.",
          ],
          [
            "Refunds. If a store refunds a coin purchase, the coins left from it are taken back, and any you'd already spent become a debt that comes off your balance until coins you buy later repay it. Episodes you unlocked stay unlocked.",
          ],
          [
            "Purchases. Google Play or the App Store handles the payment for coins and for Talebrim Unlimited, and we never see your payment details. Our subscription service, RevenueCat, receives your account's ID and your purchase receipts in order to check them. We keep your subscription's status (whether it's active, when it ends, and the plan and store it came from), so the episodes it opens can be served to you.",
          ],
          [
            "Notification token. If you turn on new-episode alerts, we store a token that lets us send alerts to your phone. Turning alerts off, or signing out, releases it. Reminders you turn on in the app, like the daily reward's, are scheduled on your phone.",
          ],
          [
            "Usage analytics. We record how the app is used: for example, which screens are opened, when an episode starts or finishes, how playback went (how long an episode took to start, pauses to load, and errors), and whether a purchase worked. Events carry IDs, counts and fixed words, never titles, what you search for, or what you write in a comment. Each event carries technical details: the app's version, your device's make and model, its operating system and version, and its screen size. Before you sign in, your events carry a random ID; when you sign in, they're linked to your account's ID, never to your name or email. We don't store your IP address or your location. You can turn analytics off at any time in Profile → Usage analytics.",
          ],
          [
            "Error and crash reports. When something goes wrong in the app, it sends us a report of the error with the app's version and your phone's model and system, so we can fix it. A report never names what you were watching.",
          ],
          [
            "Messages. When you write to us from Profile → Help, your message reaches us by email with your account's email address and ID, your name if your account has one, the app's version and your phone's model, so we can reply and look into it. Whether you write from the app or by email, we keep the conversation so we can help you.",
          ],
          [
            "On your phone. The app keeps your answer to the age check, your playback and caption settings, your recent searches, and a cache of series and episodes so it opens quickly, in its own storage on your phone. Before you sign in, it also keeps your watching progress there, and adds it to your account when you sign in. Signing out removes the cache. Your settings stay on the phone.",
          ],
        ),
      ],
    },
    {
      id: "how-we-use-it",
      heading: "How we use it",
      blocks: [
        list(
          ["to run your account and keep you signed in;"],
          ["to keep your place in each episode, your My List and your likes in step across your phones;"],
          [
            "to open the episodes you unlock with coins, with Talebrim Unlimited or after a wait, and to keep your coins, rewards and their history;",
          ],
          ["to send the new-episode alerts you've asked for;"],
          [
            "to show comments and keep them safe: we check every comment before it's posted, review reports, hide or remove comments that break our ",
            GUIDELINES_LINK,
            ", and stop accounts from commenting. To review a report, our team sees the comment with its author's comment name and account ID, and that account's other comments;",
          ],
          [
            "to answer your messages. To help with coins or a plan, our team can look up an account by its ID, never by its email address, to see its coins, unlocks and plan, and can correct its coins, with a reason you'll see in Wallet;",
          ],
          ["to understand how the app is used and fix what doesn't work, through analytics you can turn off and error reports;"],
          ["to keep the service and your account secure."],
        ),
      ],
    },
    {
      id: "who-processes-it",
      heading: "Who processes it for us",
      blocks: [
        list(
          ["Clerk: sign-in and account management."],
          [
            "Supabase: the database that holds your watching progress, My List, likes, comments, coins, rewards, unlocks, subscription status and notification token, and the series' posters and captions.",
          ],
          ["Cloudflare: storing and streaming the episodes."],
          ["PostHog: usage analytics and error reports."],
          ["Apple and Google: signing in with them, when you choose to, and payments through the App Store and Google Play."],
          ["RevenueCat: checking your purchases and your subscription."],
          [
            "Expo, with Apple's push notification service and Google Firebase Cloud Messaging: delivering new-episode alerts to your phone.",
          ],
          ["Resend: delivering the messages you send us from the app."],
          ["Vercel: hosting talebrim.com."],
        ),
        p(
          "They process data on our behalf, under their own security and privacy commitments. Most of them store data in the United States, so your data may be transferred there.",
        ),
      ],
    },
    {
      id: "how-long-we-keep-it",
      heading: "How long we keep it",
      blocks: [
        p(
          "We keep your account and its data for as long as you have an account. When you delete your account, we delete it and everything listed on our ",
          { text: "account deletion page", href: "/delete-account" },
          ": your account details, watching progress, My List, likes and tastes; your comments and everything attached to them; your unlocked episodes; your coins and their history; your reward records; your subscription status and your record at RevenueCat; your notification token; and your analytics profile and events. PostHog removes the events in the background, which can take some time.",
        ),
        p(
          "Google Play and the App Store keep their own records of your purchases. If our team corrected your coins, our admins' activity log keeps that correction, with the amount and the reason, under your account's ID, as an audit record. Copies of deleted data can remain in our providers' backups for a limited time before they're overwritten.",
        ),
      ],
    },
    {
      id: "your-choices",
      heading: "Your choices and rights",
      blocks: [
        list(
          ["Turn analytics off in Profile → Usage analytics."],
          ["Turn new-episode alerts on or off in Profile → Notifications."],
          ["Change the name other viewers see in Profile → Comment name, and undo a block in Profile → Blocked accounts."],
          [
            "Delete your account in Profile → Delete account, or by following the steps on our ",
            { text: "account deletion page", href: "/delete-account" },
            ".",
          ],
          ["Ask us for a copy of your data, or to correct it, by emailing ", email(), "."],
        ),
        p(
          "Depending on where you live, you may have further rights under data protection law, such as to object to how we use your data, or to complain to your data protection authority.",
        ),
      ],
    },
    {
      id: "children",
      heading: "Children",
      blocks: [
        p(
          "Talebrim is for adults. You must be 18 or older to use it, and we don't knowingly collect data from anyone younger. If you believe someone under 18 has an account, contact us and we'll delete it.",
        ),
      ],
    },
    {
      id: "security",
      heading: "Security",
      blocks: [
        p(
          "Data travels over encrypted connections. Your watching progress, My List and likes can be read only by your own account, which the database itself enforces.",
        ),
      ],
    },
    {
      id: "changes",
      heading: "Changes to this policy",
      blocks: [
        p(
          "When we change this policy, we update the date at the top, and we email you before a significant change takes effect.",
        ),
      ],
    },
    {
      id: "contact",
      heading: "Contact",
      blocks: [p(`${OPERATOR}, North Carolina, United States. Questions or requests about your data: `, email(), ".")],
    },
  ],
};

export const DELETE_ACCOUNT_DRAFT: PublicDocument = {
  path: "/delete-account",
  title: "Delete your Talebrim account",
  navLabel: "Delete your account",
  description: "How to delete your Talebrim account and its data, in the app or by email, and what is deleted.",
  updated: DRAFTED,
  intro: [
    p(
      `You can delete your Talebrim account at any time. Deleting it removes your account and the data saved to it, including any coins you haven't spent, and it can't be undone. Talebrim is provided by ${OPERATOR}.`,
    ),
  ],
  sections: [
    {
      id: "in-the-app",
      heading: "In the app",
      blocks: [
        steps(
          ["Open Talebrim and sign in."],
          ["Go to Profile."],
          [
            "Tap Delete account. The confirmation tells you how many coins you haven't spent, which you'll lose. Tap Delete account again to confirm.",
          ],
        ),
        p("Your account is deleted straight away, and the app signs you out."),
      ],
    },
    {
      id: "by-email",
      heading: "Without the app",
      blocks: [
        p(
          "Email ",
          email("Delete my account"),
          " from the email address on your account, with the subject \"Delete my account\". We'll delete the account within 30 days and reply to confirm. If you write from a different address, we'll ask you to confirm from the one on the account.",
        ),
      ],
    },
    {
      id: "what-is-deleted",
      heading: "What's deleted",
      blocks: [
        list(
          [
            "your account: your email address, and your name and photo if you signed in with Google, or your name if you shared it when you signed in with Apple;",
          ],
          ["your watching progress, your My List, your likes and your tastes;"],
          [
            "your comments, hidden and removed ones too, with the replies under them and the likes and reports on them; the comments you liked and reported; your comment name; and blocks, both the ones you made and other viewers' blocks of you;",
          ],
          ["the episodes unlocked on your account;"],
          ["your coins and their history, so any coins you haven't spent are lost;"],
          ["your daily reward and task records;"],
          ["your subscription status, and your record at RevenueCat, our subscription service;"],
          ["the token used to send you new-episode alerts;"],
          ["your usage analytics profile and its events."],
        ),
        p(
          "The app's data on your phone is removed when it signs you out. Your answer to the age check and your playback settings stay on the phone.",
        ),
      ],
    },
    {
      id: "what-is-kept",
      heading: "What's kept",
      blocks: [
        list(
          [
            "Google Play and the App Store keep their own records of your purchases. Deleting your account doesn't cancel a Talebrim Unlimited subscription: cancel it in Google Play or the App Store first, or it will keep renewing.",
          ],
          [
            "If our team corrected your coins, our admins' activity log keeps that correction, with the amount and the reason, under your account's ID, as an audit record.",
          ],
          ["Copies of deleted data can remain in our providers' backups for a limited time before they're overwritten."],
          ["If you've written to us, from the app or by email, we keep that conversation for as long as we need it to help you."],
        ),
      ],
    },
  ],
};

/** The drafts, in the order the footer will list them once D34 publishes them. */
export const DRAFT_PAGES = [
  HELP_DRAFT,
  COMMUNITY_GUIDELINES_DRAFT,
  TERMS_OF_USE_DRAFT,
  PRIVACY_POLICY_DRAFT,
  DELETE_ACCOUNT_DRAFT,
] as const;
