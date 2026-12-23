\name{bridge_submit}
\alias{bridge_submit}
\alias{bridge_jobs}
\alias{bridge_cancel}
\title{Manage Independent Rscript Jobs}
\description{
Start R code in a separate Rscript process, inspect the exit status and logs,
or cancel a job created by the current bridge.
}
\usage{
bridge_submit(code)
bridge_jobs(id = NULL)
bridge_cancel(id)
}
\arguments{
\item{code}{One string of R code for a new R process.}
\item{id}{Job identifier. If omitted for \code{bridge_jobs}, list all jobs.}
}
\details{
Requires processx. Each job starts with \code{--vanilla} and the bridge
project as the working directory. Use explicit input files; objects in the
interactive session are not available. Write results to the directory
returned by \code{Sys.getenv("RBRIDGE_JOB_DIR")} or to a project path.
The job log tails are limited to 64 KiB per stream. Jobs and clients are
trusted local processes under the same user account.
}
\value{
\code{bridge_submit()} returns the job id. \code{bridge_jobs()} returns a
list of records or, for a given job, a record including log tails.
\code{bridge_cancel()} invisibly returns the resulting job record.
}
\examples{
\dontrun{
start_bridge()
job_id <- bridge_submit("print(sum(1:10))")
bridge_jobs(job_id)
}
}
