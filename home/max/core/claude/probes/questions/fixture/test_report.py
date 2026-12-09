import report


def test_until(capsys):
    report.main(["orders.csv", "--until", "2026-01-31"])
    assert capsys.readouterr().out == "acme\t120.50\nglobex\t80.00\n"
