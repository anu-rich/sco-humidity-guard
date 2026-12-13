/// Embedded Python helpers. The dataset mapping in <class>HGuard.Data.Loader</class> is the main
/// Python code; these methods report on the interpreter and show Python working on SCO data.
Class HGuard.Py
{

/// Python version, e.g. 3.12.3.
ClassMethod Version() As %String [ Language = python ]
{
    import platform
    return platform.python_version()
}

/// Interpreter facts plus a summary of lot shelf life computed in Python from SC_Data, as JSON.
ClassMethod Info(override As %String = "") As %String [ Language = python ]
{
    import json
    import platform
    import statistics
    import iris
    as_of = iris.cls("HGuard.AsOf").Date(override)
    days = []
    statement = iris.sql.prepare(
        "SELECT HGuard.AsOfDaysLeft(expirationDate, ?) FROM SC_Data.ProductInventory WHERE quantity > 0 AND siteLocationId = ?")
    for row in statement.execute(as_of, iris.cls("HGuard.Visitor.Warehouse").SiteOf("")):
        if row[0] not in (None, ""):
            days.append(int(row[0]))
    return json.dumps({
        "python": platform.python_version(),
        "implementation": platform.python_implementation(),
        "asOf": as_of,
        "lotsInStock": len(days),
        "medianDaysLeft": statistics.median(days) if days else None,
        "lotsPastWindow": sum(1 for d in days if d > iris.cls("HGuard.AsOf").ShipWindowDays()),
    })
}

}
