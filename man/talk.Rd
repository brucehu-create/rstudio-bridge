\name{bridge_talk}
\alias{bridge_talk}
\alias{bridge_duo}
\alias{bridge_listen}
\alias{bridge_chat_status}
\alias{bridge_chat_stop}
\alias{bridge_agents}
\alias{bridge_register}
\title{Console Conversations Through a Dedicated Loopback Listener}
\description{
Exchange text with a Codex CLI session or a separate client over local HTTP.
The listener only exchanges text. In interactive chat the R console can run
an approved R block in the current workspace.
}
\usage{
bridge_talk(prompt = NULL, chat = interactive(), timeout = 180,
            port = NULL, backend = NULL, agent = NULL, execute = chat && interactive(),
            auto = FALSE, max_steps = 5L)
bridge_duo(prompt = NULL, second = c("review", "claude"),
           chat = interactive(), timeout = 180, port = 18766L,
           execute = chat && interactive())
bridge_listen(port = 18766L, backend = c("codex", "external"))
bridge_agents()
bridge_register(name, backend = c("external", "codex"), instructions = "",
                command = NULL, args = character())
bridge_chat_status()
bridge_chat_stop()
}
\arguments{
\item{prompt}{Optional initial message. In scripts, supply one string.}
\item{second}{An independent Codex reviewer or an explicitly selected
Claude Code CLI. Use RBRIDGE_CLAUDE to specify its executable.}
\item{chat}{Whether to read follow-up questions from the R console.}
\item{execute}{Offer to run one complete fenced R block after a local
confirmation. Only available in an interactive chat. Set FALSE for text only.}
\item{auto}{Request one local AUTO confirmation for this interactive chat.
Requires execution enabled and a single trusted named agent or default Codex.}
\item{max_steps}{Integer from 1 to 50. Maximum automatically executed
blocks per user question. The final summary can use one additional model call.}
\item{timeout}{Positive number of seconds to wait for each answer.}
\item{port}{Local TCP port. The default is 18766, or the existing chat port.}
\item{backend}{Use a logged-in Codex CLI or an external text responder.
The listener defaults to Codex and registration defaults to external.}
\item{agent}{One or more agent names, or \code{"all"}. NULL uses the
listener's default backend.}
\item{name}{A unique agent name starting with a lowercase letter, followed by
up to 31 lowercase letters, digits, underscores or hyphens. The names
codex, external and all are reserved.}
\item{instructions}{Optional role instructions sent to this agent.}
\item{command}{Optional trusted program for an external agent. Use an absolute
executable path. Reads a UTF-8 prompt from stdin and writes a reply to stdout.}
\item{args}{Arguments for that program.}
}
\details{
Requires Python 3, curl and processx. Set RBRIDGE_PYTHON or RBRIDGE_CODEX to
override executable discovery. The Codex backend starts an ephemeral thread
with the account's default model. RBRIDGE_TALK_MODEL can select an available
model. Submitted text is sent to the model provider. Manual mode sends no object names automatically. Use only text appropriate to share.

In manual mode, read all code before answering y. Approved code runs in the global environment
with your R account's full permissions. It may read or write files, access
the network or change objects. Errors do not roll changes back. Pressing
Return at the confirmation skips execution. For multiple replies select
one agent using /run @name and review the block before approval.
If the workspace service is active it records the code and audit entry.
The displayed output stays local unless you enter /result, optionally
followed by a question. This sends the displayed preview (up to 3000
characters plus a truncation notice) to the originating agent. The next
question, /clear and /exit discard pending output.

With auto enabled at startup or via /auto, type AUTO to grant full R
permissions for the conversation. Up to 50 non-hidden object names and
each output preview (including errors) go to that same agent automatically.
Generated code can access files, the network and all objects. Only use a
trusted agent in a suitable workspace. The limit counts blocks, not time
or operations within a block. /manual and /clear revoke and reset.
Interrupting or leaving chat ends the grant.

A blank line or /exit ends a conversation. /clear starts a new thread.
Use /paste, multiple input lines, then /send or /cancel.
A listener created implicitly closes on exit. An explicit listener stays
available until stopped and clears its conversation on exit.
An external client uses the temporary Bearer token file in
\code{bridge_chat_status()$token_file}, reads GET /v1/next and submits
POST /v1/reply with the matching id and text.

Call bridge_register for each additional agent. Codex roles share the account
but use separate conversations and consume individual requests. An external
agent uses its own returned token file. Poll GET /v1/next or POST /v1/heartbeat
every few seconds. After 15 seconds without contact the agent is offline.
Use /agents to check availability, @name to direct a single question, @all
to send to every available named agent, or /share @name followed by a question
to forward the previous answers. Only share text suitable for all recipients.
An unnamed legacy external responder is excluded from broadcasts.
The ready status means a local Codex executable was found, not login verification.

\code{bridge_duo} starts a temporary listener for Codex and the selected
second agent. It sends unaddressed questions to both and stops its own
listener on exit. If a listener already exists, use \code{bridge_talk}
with the registered names instead. Each response may incur provider usage.
}
\value{
\code{bridge_talk} returns the last answer invisibly, or NULL. Named queries
return a named character vector. Partial failures have NA entries and an
errors attribute. Each invocation starts a new conversation.
\code{bridge_duo} returns the same type as a named query.
\code{bridge_agents} returns a data frame of named agents.
\code{bridge_register} invisibly returns a list with registration details.
\code{bridge_chat_status} returns a list of connection details.
\code{bridge_listen} returns the status invisibly.
\code{bridge_chat_stop} invisibly indicates whether a listener was stopped.
}
\examples{
bridge_chat_status()
\dontrun{
library(RBridge)
bridge_duo("Compare two ways to count missing values")
bridge_talk("Inspect the workspace and summarize its objects", auto = TRUE)
bridge_talk("How does mean() handle missing values?")
bridge_listen()
bridge_register("review", backend = "codex", instructions = "Check assumptions.")
bridge_agents()
bridge_talk("Review this function", agent = c("codex", "review"))
bridge_chat_stop()
answer <- bridge_talk("Give an example of seq_len()", chat = FALSE)
bridge_listen(backend = "external")
bridge_chat_status()
bridge_chat_stop()
}
}
