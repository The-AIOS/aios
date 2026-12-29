# Setting up the AIOS with a team

One page for whoever leads the setup, from the first install to the first week. **A step is done when you've seen its check on that person's own computer.** "It should work now" isn't a check. Their notes are private, so ask them to show you the check and nothing more.

Copy the table at the end, one column per person, and mark each step as you see it.

## Before the day

You do these once, a few days ahead.

1. **The company's context is ready to share.** If it doesn't exist yet, run `/aios:company --create` in your own AIOS. It asks about the company and makes a private repo.
   *Check:* `/aios:company --status` shows the company, and its repo on GitHub says **Private**.
2. **Everyone can open that repo.** Invite each person's GitHub account to it.
   *Check:* each one sends you a screenshot of the repo open in their browser. An invitation they haven't accepted looks fine from your side.
3. **Everyone has the accounts they need:** a paid Claude plan, or a seat in the company's, and a GitHub account.
   *Check:* each one has signed in to claude.ai and github.com on the computer they'll use.
4. **The company agrees, in writing.** To installing apps on the computers it manages, and to where work notes will be: on each person's computer, in a private copy on that person's own GitHub, and read by Claude when a session opens them. Agree too what happens to those notes if someone leaves.
   *Check:* you have that yes from someone who can give it, and the AIOS App's installer opens on one of those computers.

## The day: on each person's computer

Allow an hour for the first person, and don't start everyone at the same moment.

5. **The AIOS App is installed.** [Download it](https://github.com/The-AIOS/aios-app/releases/latest) for Mac, Windows or Linux, and follow its first three steps. Don't skip GitHub: the backup and the company's context need it.
   *Check:* the app opens, and those three steps are marked as done.
6. **It knows who they are.** The App's fourth step is a short conversation about them and their work. They answer it themselves: nobody else can.
   *Check:* they start a new session and ask *"what do you know about me?"*. The answer is about them.
7. **Their first plan.** They type `/aios:today`.
   *Check:* today's note is in their vault, with something real from their own day in it. Empty calendar sections are normal until they connect one.
8. **Their notes have a backup.** Setup makes a private copy on their GitHub, if they signed in.
   *Check:* they ask *"is my vault backed up?"*. Then open the repo on GitHub with them: it says **Private**, and its last save is from today.
9. **They have the company's context.** They type `/aios:company --mount {the address of the company's repo}`, look at the list it shows, and say yes.
   *Check:* they ask *"what does our company do, and which file says so?"*. The answer is right and names a file.
10. **They know how to end.** They type `/aios:close-day`.
    *Check:* today's note has a *Close of Day*.

## The first week

11. **Day 2: they start alone.** Nobody sits with them.
    *Check:* they have a second plan, and what they left open yesterday is in it.
12. **Day 3: one real piece of work.** Something they had to do anyway, done with the AIOS.
    *Check:* they show you the result, and tell you what they had to correct.
13. **Day 5: fifteen minutes together.** What helped, what got in the way, what they stopped using.
    *Check:* you've written down one thing to change in the company's context, and changed it.
14. **The change reaches everyone.** Each person runs `/aios:company --sync {company}`.
    *Check:* on someone else's computer, the answer to a question about it is the new one.

## When a step doesn't pass

- **They're lost:** they write *"I'm lost"* in any session.
- **An install stops halfway:** they tell the setup session what they see on screen, word for word.
- **The company's repo doesn't open:** almost always step 2, an invitation that wasn't accepted, or another GitHub account signed in on that computer.
- **Something looks broken in the AIOS:** open an issue in [The-AIOS/aios](https://github.com/The-AIOS/aios/issues), without your company's name or anyone's data.

## What each person should hear from you

- Their notes stay in their own vault, with a private copy on their own GitHub. The company's context comes to them, and `/aios:company` sends nothing of theirs back.
- The AIOS drafts, and they decide what is sent.
- If they leave the company, what happens to their work notes is what was agreed before the day. Access to the company's repo can be taken away, but what was already copied stays on their computer.

## The table

| Step | Name | Name | Name |
|---|---|---|---|
| 2 · Can open the repo | | | |
| 3 · Accounts | | | |
| 5 · App | | | |
| 6 · Knows them | | | |
| 7 · First plan | | | |
| 8 · Backup | | | |
| 9 · Company context | | | |
| 10 · Close of day | | | |
| 11 · Second day alone | | | |
| 12 · Real work | | | |
| 13 · Fifteen minutes | | | |
| 14 · A change arrived | | | |
