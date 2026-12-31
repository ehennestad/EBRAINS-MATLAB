function members = listTeamMembers(teamName, options)
% listTeamMembers - List the members of a team and their roles
%
%   Syntax:
%       members = ebrains.idm.listTeamMembers(teamName) returns a table
%       with one row per member of the team. The team of a collab has the
%       name of the collab, which is not its title. The variables are
%           Name : Username of a user, or name of a unit or group
%           Type : "user", "unit" or "group"
%           Role : "administrator", "editor" or "viewer"
%       The rows are ordered by role, from administrator to viewer. The
%       users that belong to a unit or group are not listed one by one.
%
%       A name that no team has is reported as "Access Denied", so check
%       the spelling of the name when that error is raised.
%
%   Input Arguments
%       teamName : Name of the team to list the members of
%
%   Name-Value Arguments
%       Client : ebrains.idm.api.TeamsClient that sends the requests, one
%                for each role. Meant for tests and custom clients; a
%                default client is created otherwise.
%
%   Example:
%       members = ebrains.idm.listTeamMembers("my-collab");
%       editors = members(members.Role == "editor", :);
%
%   See also ebrains.idm.listTeams, ebrains.idm.api.TeamsClient

    arguments
        teamName (1,1) string {mustBeNonzeroLengthText}
        options.Client (1,1) ebrains.idm.api.TeamsClient = ebrains.idm.api.TeamsClient()
    end

    roles = ["administrator", "editor", "viewer"];
    membersByRole = cell(1, numel(roles));
    for i = 1:numel(roles)
        membership = options.Client.getTeamMembership(teamName, roles(i));
        membersByRole{i} = [ ...
            makeMemberTable(membership.users, "username", "user", roles(i)); ...
            makeMemberTable(membership.units, "name", "unit", roles(i)); ...
            makeMemberTable(membership.groups, "name", "group", roles(i))];
    end
    members = vertcat(membersByRole{:});
end

function memberTable = makeMemberTable(entries, nameField, type, role)
% makeMemberTable - Table of the members of one type that hold one role

    % An empty JSON list is decoded to [], which has no fields to read
    if isempty(entries)
        names = strings(0, 1);
    else
        names = reshape(string({entries.(nameField)}), [], 1);
    end

    memberTable = table(names, ...
        repmat(type, numel(names), 1), ...
        repmat(role, numel(names), 1), ...
        'VariableNames', ["Name", "Type", "Role"]);
end
