\name{start_bridge}
\alias{start_bridge}
\alias{bridge_serve}
\alias{stop_bridge}
\alias{bridge_status}
\alias{bridge_addin}
\title{Manage a Local Bridge}
\description{
Start a loopback service using the current R workspace, inspect status, or stop
the service. The standalone mode runs its own R session.
}
\usage{
start_bridge(port = 18765L, host = "127.0.0.1", project = getwd(),
             token = NULL, state_dir = NULL, max_jobs = 2L,
             open_source = interactive(), quiet = FALSE,
             history_file = NULL, source_file = NULL, guide_file = NULL)

bridge_status()

stop_bridge(server = NULL, force = FALSE)

bridge_serve(port = 18768L, project = getwd(), token = NULL,
             state_dir = NULL, max_jobs = 2L, quiet = FALSE)

bridge_addin()
}
\arguments{
\item{port}{Integer TCP port from 1 to 65535.}
\item{host}{The IPv4 loopback address. Other values are refused.}
\item{project}{Existing project directory used for job execution and state.
Interactive execution uses the current R working directory.}
\item{token}{A pre-shared secret of 32 to 512 printable ASCII characters with
no spaces. By default, generate a random token and remove it on a clean stop.}
\item{state_dir}{Private storage directory, by default \file{.rbridge} under
the project. Avoid public, shared or synced directories.}
\item{max_jobs}{Maximum concurrent independent jobs, from 1 to 16.}
\item{open_source}{Open the per-session code file in RStudio when available.}
\item{quiet}{Suppress the startup message.}
\item{history_file, source_file}{Optional distinct paths for append-only
code files. Use only files dedicated to this bridge.}
\item{guide_file}{Optional new path for the generated workspace guide.}
\item{server}{Optional handle returned by \code{start_bridge()}.}
\item{force}{Whether to cancel running jobs before shutdown.}
}
\details{
Loading the package never modifies \file{.Rprofile}. Use the RStudio Addin
or start explicitly. Only one bridge may run in a given R process.
\code{bridge_serve()} drives the event loop in non-interactive R until
an authenticated shutdown request is received. Active jobs prevent a
normal shutdown. In-process R evaluations are serialized and can block
other requests. A failed evaluation can leave partial changes in the workspace.

The client must provide the token with every request and the session id for
mutations. The token grants full execution rights. The generated logs can
include source code and should be protected. The session folder is retained
when the server stops. Never include credentials in evaluated code.
}
\value{
\code{start_bridge()} invisibly returns a handle.
\code{bridge_status()} returns a printable list including the port, session id,
project, job count and token path when available. The token value is never
printed. \code{stop_bridge()} invisibly returns a logical indicating whether
a server was stopped. Other functions invisibly return \code{NULL}.
}
\seealso{\code{\link{bridge_objects}}, \code{\link{bridge_submit}}}
\examples{
bridge_status()
\dontrun{
library(RBridge)
start_bridge()
bridge_status()
stop_bridge()
}
}
