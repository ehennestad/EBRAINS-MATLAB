classdef IdmLiveTest < matlab.unittest.TestCase
    % IdmLiveTest - Live checks of ebrains.idm.api.TeamsClient
    %
    % Lists teams through the real EBRAINS Identity Management API.
    % Tagged "LiveIntegration"; see BucketLiveTest.

    properties (Constant)
        % Collab the CI service account is an editor of. The team of a
        % collab has the name of the collab.
        TeamName = "eivihe-sandbox"
    end

    methods (Test, TestTags = {'LiveIntegration'})
        function testListTeamsFindsKnownTeam(testCase)
            client = ebrains.idm.api.TeamsClient();
            teams = client.listTeams();

            testCase.assertClass(teams, 'struct')
            testCase.assertTrue(all(isfield(teams, ["id", "name", "title", "description"])))
            testCase.verifyTrue(any(string({teams.name}) == testCase.TeamName))
        end
    end
end
