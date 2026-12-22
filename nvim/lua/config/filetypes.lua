local function helm_in_chart(path)
    if vim.fs.root(path, { "Chart.yaml" }) then
        return "helm"
    end
end

vim.filetype.add({
    extension = {
        gotmpl = "gotmpl",
        tmpl = "gotmpl",
        j2 = "jinja",
        jinja = "jinja",
        jinja2 = "jinja",
    },
    pattern = {
        [".*/templates/.*%.ya?ml"] = helm_in_chart,
        [".*/templates/.*%.tpl"] = helm_in_chart,
    },
})
