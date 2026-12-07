function view(target, options)
% view - Open a KG instance on the Knowledge Graph Search site
%
%   Syntax:
%       ebrains.kg.view(target) opens the page of the instance on the KG
%       Search site in a web browser. The page shows the released version
%       of the instance and opens without an EBRAINS login.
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
%       % Open a dataset version on the KG Search site, given its UUID
%       ebrains.kg.view("08ab00ea-3e19-4300-9d9f-c0ef0ec8e445")
%
%   To open the in-progress version of an instance, call
%   ebrains.kg.viewInstanceOnline with View="Preview".
%
%   See also ebrains.kg.edit, ebrains.kg.viewInstanceOnline

    arguments
        target
        options.Opener (1,1) function_handle = @web
    end

    ebrains.kg.viewInstanceOnline(target, View="Search", Opener=options.Opener)
end
