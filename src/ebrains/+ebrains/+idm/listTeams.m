function teams = listTeams(username, options)
% listTeams - List the teams of a user
%
%   Syntax:
%       teams = ebrains.idm.listTeams() returns a struct array with one
%       element per team of the logged-in user, with the fields id, name,
%       title and description. The team of a collab has the name of the
%       collab, which ebrains.idm.listTeamMembers takes.
%
%       teams = ebrains.idm.listTeams(username) returns the teams of the
%       user with the given username. Only an administrator of the
%       Identity Management service can list the teams of another user;
%       for everyone else the function raises an error.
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
%       members = ebrains.idm.listTeamMembers(teams(1).name);
%
%   See also ebrains.idm.listTeamMembers, ebrains.idm.api.TeamsClient

    arguments
        % TeamsClient.listTeams validates a given username
        username (1,1) string = missing
        options.Client (1,1) ebrains.idm.api.TeamsClient = ebrains.idm.api.TeamsClient()
    end

    if ismissing(username)
        teams = options.Client.listTeams();
    else
        teams = options.Client.listTeams(username);
    end
end
