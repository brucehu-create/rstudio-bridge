\name{bridge_objects}
\alias{bridge_objects}
\alias{bridge_guide}
\title{Inspect the Current Workspace}
\description{
List visible global bindings and object metadata, or explicitly refresh the
Markdown guide. The guide is generated on demand. Hidden names are skipped.
}
\usage{
bridge_objects()
bridge_guide()
}
\details{
The bridge uses global object bindings from the current session.
Active bindings are reported as unavailable. Seurat metadata requires the
optional SeuratObject package. Listing objects may evaluate delayed bindings.
}
\value{
\code{bridge_objects()} returns a list of named metadata records.
\code{bridge_guide()} returns the path of the updated guide.
}
\examples{
\dontrun{
start_bridge()
bridge_objects()
bridge_guide()
stop_bridge()
}
}
