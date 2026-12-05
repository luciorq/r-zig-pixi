go_add <- function(a, b) .Call(C_go_add, as.integer(a), as.integer(b))
go_sum <- function(n) .Call(C_go_sum, as.integer(n))
go_version <- function() .Call(C_go_version)
