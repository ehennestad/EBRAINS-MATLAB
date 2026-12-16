classdef ListTeamMembersTest < matlab.unittest.TestCase
    % ListTeamMembersTest - Unit tests for ebrains.idm.listTeamMembers
    %
    % The function receives a MockTeamsClient through its Client option, so
    % no request reaches the Identity Management API. It asks for the
    % administrators, the editors and the viewers, in that order, so
    % response k is the reply for role k. Lists are column struct arrays,
    % and empty lists are [], the shapes jsondecode gives a JSON array.

    properties
        Client ebrains.mocks.MockTeamsClient
    end

    methods (TestMethodSetup)
        function createMockClient(testCase)
            testCase.Client = ebrains.mocks.MockTeamsClient();
        end
    end

    methods (Test)
        function testListsEveryTypeAndRole(testCase)
            testCase.addMembership(users=struct('username', {'ada'}));
            testCase.addMembership( ...
                users=struct('username', {'grace'; 'alan'}), ...
                units=struct('name', {'my-unit'}));
            testCase.addMembership(groups=struct('name', {'my-group'}));

            members = ebrains.idm.listTeamMembers("my-collab", Client=testCase.Client);

            expected = table( ...
                ["ada"; "grace"; "alan"; "my-unit"; "my-group"], ...
                ["user"; "user"; "user"; "unit"; "group"], ...
                ["administrator"; "editor"; "editor"; "editor"; "viewer"], ...
                'VariableNames', ["Name", "Type", "Role"]);
            testCase.verifyEqual(members, expected);
        end

        function testRequestsEachRoleOnce(testCase)
            testCase.addMembership();
            testCase.addMembership();
            testCase.addMembership();

            ebrains.idm.listTeamMembers("my-collab", Client=testCase.Client);

            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
            testCase.Client.verifyRequestURL(1, '/teams/my-collab/administrator');
            testCase.Client.verifyRequestURL(2, '/teams/my-collab/editor');
            testCase.Client.verifyRequestURL(3, '/teams/my-collab/viewer');
        end

        function testEmptyTeamGivesEmptyTableWithVariables(testCase)
            testCase.addMembership();
            testCase.addMembership();
            testCase.addMembership();

            members = ebrains.idm.listTeamMembers("my-collab", Client=testCase.Client);

            testCase.verifySize(members, [0, 3]);
            testCase.verifyEqual(members.Properties.VariableNames, {'Name', 'Type', 'Role'});
            testCase.verifyClass(members.Name, 'string');
        end

        function testRefusedRequestIsReported(testCase)
            % Answer of idm.ebrains.eu on 2026-12-08 for a team that does not
            % exist, without its timestamp
            body = struct('statusCode', 403, 'message', 'Access Denied');
            testCase.Client.addResponse('Forbidden', body);

            testCase.verifyError( ...
                @() ebrains.idm.listTeamMembers("missing", Client=testCase.Client), ...
                'EBRAINS:Idm:getTeamMembership:Forbidden');
        end
    end

    methods (Access = private)
        function addMembership(testCase, lists)
            % Queue the answer for one role, with empty lists by default
            arguments
                testCase
                lists.users = []
                lists.units = []
                lists.groups = []
            end
            testCase.Client.addResponse('OK', struct( ...
                'users', {lists.users}, 'units', {lists.units}, 'groups', {lists.groups}));
        end
    end
end
