function edit(target, options)
% edit - Open a KG instance in the Knowledge Graph Editor
%
%   Syntax:
%       ebrains.kg.edit(target) opens the instance in the KG Editor in a
%       web browser. The editor sends you to the EBRAINS login before it
%       opens the page.
%
%   Input Arguments
%       target : Instance to open, given either as a scalar openminds.Node
%                or as the identifier of a KG instance. An identifier is
%                either a bare UUID or a full KG instance IRI. Whitespace
%                before and after the identifier is ignored.
%
%   Name-Value Arguments
%       Opener : Function that is called with the address to open. Meant
%                for tests and custom browsers; WEB is called otherwise.
%
%   Example:
%       % Open a dataset version in the KG Editor, given its UUID
%       ebrains.kg.edit("08ab00ea-3e19-4300-9d9f-c0ef0ec8e445")
%
%   See also ebrains.kg.view, ebrains.kg.viewInstanceOnline

    arguments
        target
        options.Opener (1,1) function_handle = @web
    end

    ebrains.kg.viewInstanceOnline(target, View="Editor", Opener=options.Opener)
end
