function teams = listTeams(username, options)
% listTeams - List the teams of a user
%
%   Syntax:
%       teams = ebrains.idm.listTeams() returns a table with one row per
%       team of the logged-in user. The team of a collab has the name of
%       the collab. The variables are strings:
%           Name        : Name of the team, which listTeamMembers takes
%           Title       : Title of the team
%           Description : Description of the team, "" when it has none
%           Id          : Identifier of the team
%
%       teams = ebrains.idm.listTeams(username) returns the teams of the
%       user with the given username. The Identity Management API keeps
%       the teams of another account for its administrators: for other
%       users the function raises the error
%       EBRAINS:Idm:listTeams:Forbidden.
%
%   Input Arguments
%       username : Username of the user whose teams to list. The default
%                  is the logged-in user.
%
%   Name-Value Arguments
%       Client : ebrains.idm.api.TeamsClient that sends the requests.
%                Meant for tests and custom clients; a default client is
%                created otherwise.
%
%   Example:
%       teams = ebrains.idm.listTeams();
%       members = ebrains.idm.listTeamMembers(teams.Name(1));
%
%   See also ebrains.idm.listTeamMembers, ebrains.idm.api.TeamsClient

    arguments
        % TeamsClient.listTeams validates a given username
        username (1,1) string = missing
        options.Client (1,1) ebrains.idm.api.TeamsClient = ebrains.idm.api.TeamsClient()
    end

    if ismissing(username)
        entries = options.Client.listTeams();
    else
        entries = options.Client.listTeams(username);
    end

    teams = table( ...
        getTextColumn(entries, "name"), ...
        getTextColumn(entries, "title"), ...
        getTextColumn(entries, "description"), ...
        getTextColumn(entries, "id"), ...
        VariableNames=["Name", "Title", "Description", "Id"]);
end

function textColumn = getTextColumn(entries, fieldName)
% getTextColumn - String column with the values of one field of the teams

    % An empty JSON list is decoded to [], which has no fields to read
    if isempty(entries)
        textColumn = strings(0, 1);
        return
    end

    % A JSON null is decoded to [], which string does not convert
    values = {entries.(fieldName)};
    values(cellfun(@isempty, values)) = {""};
    textColumn = reshape(string(values), [], 1);
end
