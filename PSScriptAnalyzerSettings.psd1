@{
    Severity     = @('Error', 'Warning')

    ExcludeRules = @(
        # Console output is part of the script's UX (progress and final summary)
        'PSAvoidUsingWriteHost'
    )
}
