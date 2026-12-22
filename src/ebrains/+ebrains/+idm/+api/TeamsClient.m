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
%       client.addTeamUser("my-collab", "editor", "username")
%
%   See also ebrains.idm.listTeamMembers,
%   ebrains.collab.api.CollabsClient.addTeamUser,
%   ebrains.common.constant.IdmApiBaseUrl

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

        function addTeamUser(obj, teamName, role, username)
        % addTeamUser - Add a user to a team, or raise the role of a member
        %
        %   client.addTeamUser(teamName, role, username) gives the user the
        %   role "viewer", "editor" or "administrator" in the team. A user
        %   holds one role in a team: a user who is not in the team is
        %   added to it, and a member with a lower role is moved up to the
        %   given one.
        %
        %   The answers below were seen on the integration server,
        %   idm-int.ebrains.eu, with the token of an administrator of the
        %   team.
        %
        %   A 403 (Forbidden) has several causes, and the message of the
        %   error holds the text the API gives for each:
        %       - "Access Denied": the team does not exist, or the account
        %         sending the request is not in the team (the second seen
        %         on idm.ebrains.eu).
        %       - "This user already has this role level.": the user holds
        %         the role already.
        %       - "This user already has a higher level role, ...": the
        %         user holds a higher role, which is left as it is.
        %
        %   A 404 (Not Found) means that no account has the username.
        %
        %   ebrains.collab.api.CollabsClient.addTeamUser sends the same
        %   change through the Collaboratory API.

            arguments
                obj (1,1) ebrains.idm.api.TeamsClient
                teamName (1,1) string {mustBeNonzeroLengthText}
                role (1,1) string {mustBeMember(role, ["viewer", "editor", "administrator"])}
                username (1,1) string {mustBeNonzeroLengthText}
            end

            % The endpoint is a PUT without a body, which MATLAB warns
            % about on purpose. The warning is off for this request only.
            warnState = warning('off', 'MATLAB:http:BodyExpectedFor');
            warningCleanup = onCleanup(@() warning(warnState));

            request = obj.initializeRequestMessage("PUT");
            apiUri = ebrains.common.internal.buildApiUri(...
                ebrains.common.constant.IdmApiBaseUrl(), ...
                ["teams", teamName, role, "users", username]);
            response = obj.sendRequest(request, apiUri);

            if response.StatusCode ~= matlab.net.http.StatusCode.NoContent
                obj.throwError("addTeamUser", response)
            end
        end
    end
end
