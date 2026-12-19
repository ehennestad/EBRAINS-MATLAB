classdef TeamsClient < ebrains.common.internal.HttpClient
% TeamsClient - Client for the team endpoints of the EBRAINS Identity Management API
%
%   Each method mirrors one endpoint under /teams of the Identity
%   Management (IDM) REST API. The team of a collab has the name of the
%   collab.
%
%   The requests go to the Identity Management server of the Environment
%   preference: idm.ebrains.eu for "prod" (the default) and
%   idm-int.ebrains.eu for "int". ebrains.useEnvironment sets the
%   preference for the current MATLAB session.
%
%   Example:
%       client = ebrains.idm.api.TeamsClient();
%       membership = client.getTeamMembership("my-collab", "editor");
%
%   See also ebrains.idm.listTeamMembers, ebrains.common.constant.IdmApiBaseUrl

    properties (Constant, Access = protected)
        ErrorIdPrefix = "EBRAINS:Idm"
    end

    methods
        function membership = getTeamMembership(obj, teamName, role)
        % getTeamMembership - Get the users, units and groups that hold a role in a team
        %
        %   membership = client.getTeamMembership(teamName, role) returns
        %   a struct with the fields users, units and groups. Each field
        %   lists the members that were given the role "viewer", "editor"
        %   or "administrator" in the team: a struct array, or [] when no
        %   member of that type has the role.
        %
        %   The API answers 403 (Forbidden) for a team that does not
        %   exist, so a misspelled team name is reported as "Access
        %   Denied".

            arguments
                obj (1,1) ebrains.idm.api.TeamsClient
                teamName (1,1) string {mustBeNonzeroLengthText}
                role (1,1) string {mustBeMember(role, ["viewer", "editor", "administrator"])}
            end

            request = obj.initializeRequestMessage("GET");
            apiUri = ebrains.common.internal.buildApiUri(...
                ebrains.common.constant.IdmApiBaseUrl(), ["teams", teamName, role]);
            response = obj.sendRequest(request, apiUri);

            if response.StatusCode == "OK"
                membership = response.Body.Data;
            else
                obj.throwError("getTeamMembership", response)
            end
        end
    end
end
