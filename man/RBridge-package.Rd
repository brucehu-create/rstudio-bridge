\name{RBridge-package}
\alias{RBridge}
\alias{RBridge-package}
\docType{package}
\title{RBridge for Trusted Local Clients}
\description{
An HTTP interface to an interactive R session, including structured execution
results, object previews, a session history and independent Rscript jobs.
Loading the package does not start a server or edit startup files.
Use \code{\link{bridge_talk}()} for console chat over its own local port.
}
\details{
Use \code{\link{start_bridge}()} in the R console, inspect
\code{\link{bridge_status}()} and shut down with \code{\link{stop_bridge}()}.
The optional Python client is installed at
\code{system.file("python", "rbridge_client.py", package = "RBridge")}.
Requests execute arbitrary R code with your privileges. Allow only trusted
clients. Keep token files, the project and all logs private.
}
\seealso{\code{\link{bridge_serve}}, \code{\link{bridge_submit}},
\code{\link{bridge_objects}}}
\examples{
library(RBridge)
bridge_status()
}
